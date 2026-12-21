#!/usr/bin/env bash
# Builds the el9 RPM of this checkout on this machine, the way the "Package RPM Artifact (Fork)"
# workflow does in CI, but from caches kept on this machine: it keeps working when GitHub,
# ghcr.io, buildcurl.com or the package registries are down.
#
#   script/build_rpm_local.sh setup                  once: download and unpack the pkgr el:9 image
#   script/build_rpm_local.sh refresh                online: update the git mirrors (GitHub sources)
#   script/build_rpm_local.sh build [options]        build the RPM of a commit
#   script/build_rpm_local.sh status                 what is cached, and how old
#
# build options:
#   --ref REF        commit to build (default HEAD of this checkout; only committed state is built)
#   --offline        run the build in a sandbox without any network; everything has to be cached
#   --no-refresh     do not update the git mirrors before the build (an offline build never does)
#   --keep-work      keep the clone of the sources in $PKGR_BUILD_HOME/work
#
# What is cached under $PKGR_BUILD_HOME (default /data/pkgr-build):
#   rootfs-el9/        the pkgr packaging image, unpacked (pinned by digest in image.digest)
#   git/github.com/    bare mirrors of every GitHub repository the build clones
#                      (installer, add-ons, buildpacks, git gems), found in .pkgr.yml, .buildpacks, Gemfile.lock
#   cache/toolchains/  Ruby archives compiled by the image (no buildcurl.com needed)
#   cache/app/         gems, node modules, npm and cargo caches of earlier builds
#   cache/mirror/      other downloads of the build (Node, Ruby sources, ...), kept by URL
#   output/            the RPMs
# A build online fills the caches; a later build with --offline uses nothing else. A change of
# Gemfile.lock, package-lock.json, the Ruby or Node version needs one online build first.
#
# Needs: sudo without password (the sandbox is bubblewrap run as root), bwrap, git, curl, python3,
# PostgreSQL server binaries (a private cluster is started for the asset build), about 10 GB.

set -euo pipefail

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SHIMS="$SRC/script/rpm_local_build"
BASE="${PKGR_BUILD_HOME:-/data/pkgr-build}"
IMAGE_REPO="pkgr/pkgr/el"
# The image of the pkgr commit that .github/workflows/packager-fork-artifact.yml pins as pkgr_version.
IMAGE_TAG="${PKGR_IMAGE_TAG:-9-464bf8952136b6ff4d46088545d153e5290d2ad8}"
PG_PORT="${PKGR_PG_PORT:-54329}"
ROOTFS="$BASE/rootfs-el9"

say()  { printf '%s\n' "$*"; }
warn() { printf 'warning: %s\n' "$*" >&2; }
die()  { printf 'error: %s\n' "$*" >&2; exit 1; }

need() { command -v "$1" >/dev/null 2>&1 || die "$1 is required"; }

dirs() { mkdir -p "$BASE"/{image/blobs,git/github.com,cache/app,cache/toolchains,cache/mirror,output,work,pg-socket}; }

# ---------------------------------------------------------------- image

registry_token() {
  curl -fsS "https://ghcr.io/token?scope=repository:$IMAGE_REPO:pull" | python3 -I -c 'import sys,json; print(json.load(sys.stdin)["token"])'
}

# Downloads the amd64 image behind <tag or digest> into image/ and echoes its index digest.
image_download() {
  local ref="$1" token index md
  token="$(registry_token)"
  local auth=(-H "Authorization: Bearer $token")
  index="$(curl -fsS "${auth[@]}" -D "$BASE/image/index.headers" -H "Accept: application/vnd.oci.image.index.v1+json" \
    "https://ghcr.io/v2/$IMAGE_REPO/manifests/$ref")"
  printf '%s' "$index" > "$BASE/image/index.json"
  md="$(printf '%s' "$index" | python3 -I -c 'import sys,json; m=json.load(sys.stdin)["manifests"]; print([x for x in m if x.get("platform",{}).get("architecture")=="amd64"][0]["digest"])')"
  curl -fsS "${auth[@]}" -H "Accept: application/vnd.oci.image.manifest.v1+json" \
    "https://ghcr.io/v2/$IMAGE_REPO/manifests/$md" > "$BASE/image/manifest.json"
  python3 -I - "$BASE/image" <<'PY' > "$BASE/image/digests.txt"
import json,sys
m=json.load(open(sys.argv[1]+"/manifest.json")); print(m["config"]["digest"]); seen=set()
for l in m["layers"]:
    if l["digest"] not in seen: seen.add(l["digest"]); print(l["digest"])
PY
  local d f
  while read -r d; do
    f="$BASE/image/blobs/${d#sha256:}"
    if [ ! -s "$f" ] || [ "$(sha256sum "$f" | cut -c1-64)" != "${d#sha256:}" ]; then
      curl -fsSL "${auth[@]}" -o "$f" "https://ghcr.io/v2/$IMAGE_REPO/blobs/$d"
    fi
    [ "$(sha256sum "$f" | cut -c1-64)" = "${d#sha256:}" ] || die "checksum mismatch for $d"
  done < "$BASE/image/digests.txt"
  python3 -I -c 'import sys,hashlib; print("sha256:"+hashlib.sha256(open(sys.argv[1],"rb").read()).hexdigest())' "$BASE/image/index.json"
}

# Unpacks the layers of the downloaded image into <target> (needs sudo to keep the ownership).
image_unpack() {
  local target="$1" h
  sudo rm -rf "$target"; sudo mkdir -p "$target"
  python3 -I -c 'import json,sys; [print(l["digest"].split(":")[1]) for l in json.load(open(sys.argv[1]))["layers"]]' "$BASE/image/manifest.json" |
  while read -r h; do
    # whiteouts: remove what a layer deletes before the layer is applied
    tar -tzf "$BASE/image/blobs/$h" | python3 -I -c '
import sys,os
root=sys.argv[1]
for line in sys.stdin:
    p=line.strip().lstrip("./")
    d,b=os.path.split(p)
    if b==".wh..wh..opq": print("OPAQUE",os.path.join(root,d))
    elif b.startswith(".wh."): print("DELETE",os.path.join(root,d,b[4:]))
' "$target" | while read -r kind path; do
      case "$kind" in
        DELETE) sudo rm -rf -- "$path" ;;
        OPAQUE) sudo find "$path" -mindepth 1 -maxdepth 1 -exec rm -rf {} + 2>/dev/null || true ;;
      esac
    done
    sudo tar -xpzf "$BASE/image/blobs/$h" -C "$target" --exclude='.wh.*' --exclude='./dev/*'
  done
  sudo touch "$target/etc/resolv.conf"
}

cmd_setup() {
  need curl; need python3; need bwrap; need git; sudo -n true 2>/dev/null || die "sudo without password is required"
  dirs
  if [ -d "$ROOTFS/usr/local/bin" ] && [ -s "$BASE/image.digest" ] && [ "${1:-}" != "--force" ]; then
    say "image already set up: $(cat "$BASE/image.digest")  (use 'setup --force' to download again)"; return
  fi
  say "downloading $IMAGE_REPO:$IMAGE_TAG from ghcr.io ..."
  local digest; digest="$(image_download "$IMAGE_TAG")"
  say "unpacking $digest ..."
  image_unpack "$ROOTFS"
  printf '%s\n' "$digest" > "$BASE/image.digest"
  say "image ready: $digest"
}

# ---------------------------------------------------------------- git mirrors

# GitHub repositories the build clones, as owner/repo lines.
github_sources() {
  local root="$1"
  cat "$root/.pkgr.yml" "$root/.buildpacks" "$root/Gemfile.lock" 2>/dev/null |
    grep -oE 'https://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+' |
    sed -E 's#https://github\.com/##; s#\.git$##' | sort -u
}

mirror_repo() {
  local slug="$1" dir="$BASE/git/github.com/$1.git"
  mkdir -p "$(dirname "$dir")"
  if [ -d "$dir" ]; then
    timeout 300 git -C "$dir" remote update --prune >/dev/null 2>&1 && say "  updated $slug" || warn "could not update the mirror of $slug (kept as it is)"
  else
    timeout 600 git clone -q --mirror "https://github.com/$slug.git" "$dir" && say "  mirrored $slug" || die "cannot mirror $slug and there is no copy yet"
  fi
}

cmd_refresh() {
  need git; dirs
  local root="$SRC" repo
  say "git mirrors in $BASE/git/github.com:"
  while read -r repo; do mirror_repo "$repo"; done < <(github_sources "$root")
}

# ---------------------------------------------------------------- postgres for the asset build

PG_STARTED=0
pg_bin() { ls -d /usr/lib/postgresql/*/bin 2>/dev/null | sort -V | tail -1; }

pg_start() {
  local bin; bin="$(pg_bin)"; [ -n "$bin" ] || die "no PostgreSQL server binaries found in /usr/lib/postgresql"
  local data="$BASE/pg" sock="$BASE/pg-socket"
  if [ ! -f "$data/PG_VERSION" ]; then
    "$bin/initdb" -D "$data" -U postgres --auth=trust -E UTF8 >/dev/null
  fi
  if ! "$bin/pg_ctl" -D "$data" status >/dev/null 2>&1; then
    "$bin/pg_ctl" -D "$data" -o "-p $PG_PORT -k $sock -c listen_addresses= -c max_connections=50" -l "$data/server.log" -w start >/dev/null
    PG_STARTED=1
  fi
  local psql=("$bin/psql" -h "$sock" -p "$PG_PORT" -U postgres -Atq)
  "${psql[@]}" -c "select 1 from pg_roles where rolname='app'" | grep -q 1 || "${psql[@]}" -c "create role app login superuser password 'p4ssw0rd'"
  "${psql[@]}" -c "select 1 from pg_database where datname='app'" | grep -q 1 || "${psql[@]}" -c "create database app owner app"
}

pg_stop() {
  [ "$PG_STARTED" = 1 ] && "$(pg_bin)/pg_ctl" -D "$BASE/pg" -m fast stop >/dev/null 2>&1 || true
}

# ---------------------------------------------------------------- build

sandbox() { # sandbox <offline 0|1> -- command...
  local offline="$1"; shift 2
  local net=()
  [ "$offline" = 1 ] && net=(--unshare-net)
  sudo touch "$ROOTFS/etc/resolv.conf"
  sudo bwrap \
    --bind "$ROOTFS" / --proc /proc --dev /dev \
    --ro-bind /etc/resolv.conf /etc/resolv.conf \
    --ro-bind "$SHIMS/sudo" /usr/local/sbin/sudo \
    --ro-bind "$SHIMS/curl" /usr/local/sbin/curl \
    --ro-bind "$SHIMS/wget" /usr/local/sbin/wget \
    --ro-bind "$SHIMS/mirror_proxy.py" /usr/local/sbin/pkgr-mirror-proxy \
    --ro-bind "$SHIMS/gemrc" /usr/local/etc/pkgr-gemrc \
    --ro-bind "$SHIMS/gitconfig" /etc/gitconfig \
    --ro-bind "$BASE/git" /pkgr/git \
    --bind "$BASE/cache/mirror" /pkgr/mirror \
    --bind "$BASE/pg-socket" /pkgr/pgsock \
    --bind "$WORK/tmp" /tmp \
    --bind "$WORK/app" /pkgr/app --bind "$BASE/cache/app" /pkgr/cache \
    --bind "$BASE/cache/toolchains" /pkgr/toolchains --bind "$BASE/output" /pkgr/output \
    --unshare-pid --unshare-ipc --unshare-uts --die-with-parent "${net[@]}" \
    --cap-drop ALL --cap-add cap_chown --cap-add cap_dac_override --cap-add cap_fowner --cap-add cap_fsetid \
    --cap-add cap_kill --cap-add cap_setgid --cap-add cap_setuid --cap-add cap_setpcap --cap-add cap_net_bind_service \
    --cap-add cap_sys_chroot --cap-add cap_mknod --cap-add cap_setfcap \
    --clearenv --setenv PATH /usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin --setenv TARGET el:9 \
    --setenv HOME /root --setenv LANG C.UTF-8 --setenv PKGR_OFFLINE "$offline" --chdir /pkgr/output \
    "$@"
}

# packaging/setup downloads the BIM tools with `wget --tries 3` and carries on when that fails, which
# would silently leave them out of the package. Check that every one of them made it into the RPM.
verify_rpm() {
  local rpm="$1" app="$2" url file missing=0 listing
  listing="$(sandbox 1 -- rpm -qlp "/pkgr/output/$(basename "$rpm")" 2>/dev/null)" || die "cannot read $rpm"
  while read -r url; do
    file="/opt/openproject/vendor/bim/$(basename "$url")"
    grep -xF "$file" <<<"$listing" >/dev/null || { warn "missing in the RPM: $file (download of $url failed)"; missing=1; }
  done < <(grep -oE 'wget [^|]*https?://[^ ]+' "$app/packaging/setup" | grep -oE 'https?://[^ ]+')
  [ "$missing" = 0 ] || { mv "$rpm" "$rpm.incomplete"; die "the RPM is incomplete, kept as $rpm.incomplete"; }
}

cmd_build() {
  local ref=HEAD offline=0 refresh=1 keep=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --ref) ref="$2"; shift ;;
      --offline) offline=1; refresh=0 ;;
      --no-refresh) refresh=0 ;;
      --keep-work) keep=1 ;;
      *) die "unknown option $1" ;;
    esac
    shift
  done
  need git; need bwrap; need python3; sudo -n true 2>/dev/null || die "sudo without password is required"
  [ -d "$ROOTFS/usr/local/bin" ] || die "no image yet: run '$0 setup' first"
  dirs
  exec 9>"$BASE/build.lock"; flock -n 9 || die "another build is running (lock $BASE/build.lock)"

  local sha; sha="$(git -C "$SRC" rev-parse --verify "$ref^{commit}")" || die "unknown ref $ref"
  local short="${sha:0:7}"
  WORK="$BASE/work"
  sudo rm -rf "$WORK/app" "$WORK/tmp"; mkdir -p "$WORK/tmp"   # /tmp of the sandbox is thrown away after each build
  git clone -q "$SRC" "$WORK/app"; git -C "$WORK/app" checkout -q --detach "$sha"

  if [ "$refresh" = 1 ]; then
    say "updating git mirrors (use --no-refresh to skip) ..."
    cmd_refresh || warn "mirror refresh failed, building from the mirrors that exist"
  fi
  # every GitHub source of this commit must be mirrored
  local repo
  while read -r repo; do
    [ -d "$BASE/git/github.com/$repo.git" ] || die "no git mirror of $repo yet: run '$0 refresh' while GitHub is reachable"
  done < <(github_sources "$WORK/app")

  # the version is read with the Ruby of the image, like the workflow does with the Ruby of the runner
  local version
  version="$(sandbox 0 -- /usr/local/bin/ruby -r /pkgr/app/lib/open_project/version.rb -e 'puts OpenProject::VERSION' 2>/dev/null | tail -1)"
  [ -n "$version" ] || die "cannot read the version"
  local iteration; iteration="$(date +%s).$short.el9"
  local name="${PKGR_PACKAGE_NAME:-shanjian/openproject}"

  pg_start; trap pg_stop EXIT
  local dburl="postgres://app:p4ssw0rd@localhost/app?host=/pkgr/pgsock&port=$PG_PORT"
  # pkgr takes the build environment as one newline separated list
  local env_list="DATABASE_URL=$dburl"
  env_list+=$'\nNPM_CONFIG_REGISTRY=http://127.0.0.1:4873/npm/'
  env_list+=$'\nGEMRC=/usr/local/etc/pkgr-gemrc'
  env_list+=$'\nBUNDLE_MIRROR__HTTPS://RUBYGEMS__ORG/=http://127.0.0.1:4873/rubygems/'
  # npm talks to the local mirror, which serves its cache; cargo has to be told
  if [ "$offline" = 1 ]; then env_list+=$'\nCARGO_NET_OFFLINE=true'; fi

  say "building $name $version ($iteration) from $short, offline=$offline ..."
  local log="$BASE/output/build-$short.log"
  # the registry mirror runs next to pkgr for the whole build
  sandbox "$offline" -- /bin/sh -c 'python3 /usr/local/sbin/pkgr-mirror-proxy & sleep 1; exec "$@"' sh \
    /usr/local/bin/pkgr package /pkgr/app --clean --auto --compile-cache-dir /pkgr/cache \
    --name "$name" --version "$version" --iteration "$iteration" --debug=true --env "$env_list" 2>&1 | tee "$log" | grep -E '^(-----> |=====> |      [!]|.*ERROR)' || true
  local rpm; rpm="$(ls -t "$BASE"/output/*"$iteration"*.rpm 2>/dev/null | head -1 || true)"
  [ -n "$rpm" ] || die "no RPM was produced, see $log"
  sudo chown "$(id -u):$(id -g)" "$rpm"
  verify_rpm "$rpm" "$WORK/app"
  [ "$keep" = 1 ] || sudo rm -rf "$WORK/app"
  sudo rm -rf "$WORK/tmp"
  say "done: $rpm"
  say "  $(du -h "$rpm" | cut -f1), sha256 $(sha256sum "$rpm" | cut -c1-64)"
}

cmd_status() {
  say "base:        $BASE"
  say "image:       $( [ -s "$BASE/image.digest" ] && cat "$BASE/image.digest" || echo 'not set up')"
  say "rootfs:      $( [ -d "$ROOTFS" ] && sudo du -sh "$ROOTFS" | cut -f1 || echo '-')"
  say "git mirrors: $(find "$BASE/git/github.com" -maxdepth 2 -name '*.git' 2>/dev/null | wc -l) repositories"
  find "$BASE/git/github.com" -maxdepth 2 -name '*.git' 2>/dev/null | sort | while read -r d; do
    say "   ${d#$BASE/git/github.com/}  last fetched $(date -r "$d/FETCH_HEAD" '+%F' 2>/dev/null || date -r "$d" '+%F')"
  done
  say "toolchains:  $(ls "$BASE/cache/toolchains" 2>/dev/null | grep -c tgz) archives, $(sudo du -sh "$BASE/cache/toolchains" 2>/dev/null | cut -f1)"
  say "app cache:   $(sudo du -sh "$BASE/cache/app" 2>/dev/null | cut -f1)"
  say "downloads:   $(ls "$BASE/cache/mirror" 2>/dev/null | grep -c '\.body$') files, $(du -sh "$BASE/cache/mirror" 2>/dev/null | cut -f1)"
  say "rpms:"; ls -lt "$BASE"/output/*.rpm 2>/dev/null | head -5 | awk '{print "   "$6" "$7" "$9" ("$5" bytes)"}'
}

case "${1:-}" in
  setup)   shift; cmd_setup "$@" ;;
  refresh) shift; cmd_refresh "$@" ;;
  build)   shift; cmd_build "$@" ;;
  status)  shift; cmd_status "$@" ;;
  *) sed -n '2,/^$/p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
