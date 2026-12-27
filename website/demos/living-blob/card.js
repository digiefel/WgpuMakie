// How the card of this demo moves in the gallery: see `gallery-cards.js`.
import { between, smooth } from '../../helpers.js'
export const from = 8, rate = 60

/** The scatter plot becomes the blob and comes back, again and again. Meanwhile the camera swings to one side. */
export function begin(figure) {
  const PERIOD = 14, BLOB = [1.5, 12]
  const axis = figure.content.find(({ type }) => type === 'Axis').blockscene.plots.flatMap(plot => [plot, ...plot.plots]).filter(plot => 'seen' in plot)
  const { scene } = figure.content.find(({ type }) => type === 'LScene'), [plot] = scene.plots, far = Math.hypot(...scene.eyeposition)
  return time => {
    const at = time % PERIOD, share = between((at - BLOB[0]) / (BLOB[1] - BLOB[0]), 0, 1), turn = 0.8 * Math.sin(Math.PI * share) ** 2, [s, c] = [Math.sin(turn), Math.cos(turn)]
    const seen = 1 - smooth(between(at - BLOB[0], 0, 1)) + smooth(between(at - BLOB[1], 0, 1))
    for (const part of axis) part.change({ seen })
    scene.change({ eyeposition: [-s * far, 0, c * far] })
    // The light comes from the upper left of the camera.
    plot.change({ alive: share > 0 && share < 1 ? 1 : 0, light: [-0.5 * c - 0.62 * s, 0.6, -0.5 * s + 0.62 * c] })
  }
}
