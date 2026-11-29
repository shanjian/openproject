#!/usr/bin/env bash
# db_fingerprint.sh - read-only fingerprint of the OpenProject database.
#
# Companion to OS_AND_POSTGRESQL_UPGRADE_PLAYBOOK.md. Run it with OpenProject STOPPED (so nothing
# changes underneath it) before and after a database migration, then diff the two outputs:
#
#   ./db_fingerprint.sh > fingerprint-before.txt
#   ...migrate...
#   ./db_fingerprint.sh > fingerprint-after.txt
#   diff fingerprint-before.txt fingerprint-after.txt
#
# It connects with the application's own DATABASE_URL (read through `sudo openproject config:get`),
# so it always talks to whatever server OpenProject is configured for. The URL (which contains the
# password) is used inside command substitution only and is never printed.
#
# Needs: sudo, the `openproject` CLI, and psql in PATH. Writes nothing.
set -u

URL=$(sudo openproject config:get DATABASE_URL) || { echo "cannot read DATABASE_URL" >&2; exit 1; }
q() { psql "$URL" -X -At -c "$1"; }

echo "### server_version (informational; expected to differ across a migration)"; q "show server_version"
echo "### encoding/collation";   q "select pg_encoding_to_char(encoding)||' '||datcollate||' '||datctype from pg_database where datname=current_database()"
echo "### latest migration";     q "select max(version) from schema_migrations"
echo "### extensions";           q "select extname from pg_extension order by 1"
echo "### roles (non-system)";   q "select rolname||' super='||rolsuper||' createdb='||rolcreatedb from pg_roles where rolname !~ '^pg_' order by 1"
echo "### object counts"
q "select 'tables='||count(*) from information_schema.tables where table_schema='public' and table_type='BASE TABLE'"
q "select 'views='||count(*) from information_schema.views where table_schema='public'"
q "select 'indexes='||count(*) from pg_indexes where schemaname='public'"
q "select 'constraints='||count(*) from pg_constraint c join pg_namespace n on n.oid=c.connamespace where n.nspname='public'"
q "select 'triggers='||count(*) from pg_trigger t join pg_class c on c.oid=t.tgrelid join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and not t.tgisinternal"
q "select 'functions='||count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public'"
q "select 'sequences='||count(*) from pg_sequences where schemaname='public'"
echo "### sequence positions"
q "select sequencename||'|'||coalesce(last_value::text,'null') from pg_sequences where schemaname='public' order by 1"
echo "### per-table exact row counts"
q "select table_name||'|'||(xpath('/row/c/text()', query_to_xml(format('select count(*) as c from %I.%I', table_schema, table_name), false, true, '')))[1]::text
   from information_schema.tables where table_schema='public' and table_type='BASE TABLE' order by 1"
echo "### end"
