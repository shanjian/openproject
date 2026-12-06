/**
 * Returns an absolute asset path from the assets/videos/ folder
 *
 * e.g., to access:
 * frontend/src/assets/videos/example/demo.mp4
 *
 * use
 * videoPath('example/demo.mp4')
 *
 *
 * @param video Path to the video starting from frontend/src/assets/videos
 */
export function videoPath(video:string):string {
  return `${globalThis.__webpack_public_path__}assets/videos/${video}`;
}
