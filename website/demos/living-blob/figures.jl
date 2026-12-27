# The figures of the living blob, from the program that its page shows.
include("../../scripts/page.jl")
module Blob
include("living-blob.jl")
end
for (name, most) in (("desktop", 1_000_000), ("phone", 300_000))
    figure, axis, plot, _ = Blob.living_blob(few(most); count = 0.4 * few(most))
    ## Here the scene of the blob reaches beyond the figure, for a window of another shape.
    scene = only(filter(block -> block isa LScene, figure.content)).scene
    beyond, camera = 600, cameracontrols(scene)
    camera.fov[] = 2atand(tand(camera.fov[] / 2) * (700 + 2beyond) / 700)
    scene.viewport[] = Rect2i(-beyond, -beyond, 900 + 2beyond, 700 + 2beyond)
    update_cam!(scene, camera)
    save_page("living-blob/blob-$name", figure, axis => fades())
end

# The card in the gallery
let (figure, axis, plot, _) = Blob.living_blob(10_000; count = 10_000, size = (960, 600))
    plot.marker, plot.markersize = :circle, 14
    save_page("living-blob/card", figure, axis => fades())
end
