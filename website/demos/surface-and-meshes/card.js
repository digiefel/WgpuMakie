// How the card of this demo moves in the gallery: see `gallery-cards.js`.
import { look, orbit, TURNING } from '../../helpers.js'
export const from = 0, rate = TURNING

/** The camera turns around the scene, nearer to it than in the demo, because the card is small. */
export function begin(figure) {
  const { scene } = figure.content[0], { start } = orbit(scene), far = 0.75 * Math.hypot(...scene.eyeposition.map((v, k) => v - scene.lookat[k]))
  return time => look(scene, start.turn + 0.2 * time, start.tilt, far)
}
