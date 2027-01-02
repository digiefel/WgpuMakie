// What each plot is, in the order of the page. `plot` and `grows` are the first two columns of times.txt.
const GROUPS = [
  { title: "More points", text: "From 1,000 to 10 million points or triangles. Markers have size 9 and lines are 1.5 wide, Makie's defaults.", plots: [
    { plot: "scatter 2D walk", grows: "points", name: "scatter!, points along a random walk", text: "With aaa alone, 1 million points take three times as long as with all off, because every marker is mixed into those below it. With ftbc too, they take half as long as with all off. At 10 million points, aaa takes 5 times as long as all off, and aaa with ftbc twice as long." },
    { plot: "scatter 2D anywhere", grows: "points", name: "scatter!, points anywhere", text: "Here fewer markers lie on top of each other, so ftbc helps less: at 1 million points it takes aaa from 30 to 23 ms, while all off takes 10 ms." },
    { plot: "lines 2D walk", grows: "points", name: "lines!, along a random walk", text: "All settings stay close together at every size. ftbc gains nothing here." },
    { plot: "lines 2D anywhere", grows: "points", name: "lines!, from anywhere to anywhere", text: "Every line crosses the whole plot, so each pixel has many lines on top of each other. This is the worst case for aaa: 5 times as long as all off at 1 million points. With ftbc it takes as long as all off." },
    { plot: "scatter 3D anywhere", grows: "points", name: "scatter! in 3D, points anywhere", text: "In 3D, aaa sorts the markers again whenever the scene turns. It takes 4 times as long as all off at 1 million points, and 8 times at 10 million. ftbc does nothing in 3D." },
    { plot: "lines 3D walk", grows: "points", name: "lines! in 3D, along a random walk", text: "As with markers, aaa falls behind from 1 million points on. The other settings stay close together." },
    { plot: "surface", grows: "triangles", name: "surface!", text: "aaa does nothing for triangles. gbaa gives each triangle corners of its own, so 10 million triangles take more than twice as long." },
    { plot: "cubes", grows: "triangles", name: "meshscatter! of cubes", text: "gbaa smooths straight sides well. At 10 million triangles it is the slowest." },
    { plot: "spheres", grows: "spheres", name: "meshscatter! of spheres", text: "msaa is the slowest from 10,000 spheres on, and takes 5 times as long as the others at 1 million. gbaa misses some of the round outlines." },
    { plot: "band", grows: "triangles", name: "band!", text: "The band is made of triangles, so only gbaa, fxaa and msaa smooth its edge." }] },
  { title: "With transparency", text: "", plots: [
    { plot: "scatter 2D anywhere 0.3", grows: "points", name: "scatter! with alpha = 0.3, points anywhere", text: "Transparent markers are always mixed into those below, so aaa adds no time. gbaa and fxaa do nothing for them. ftbc takes a tenth to a third off the time, from 100,000 points on." },
    { plot: "lines 2D walk 0.3", grows: "points", name: "lines! with alpha = 0.3, along a random walk", text: "ftbc only gains something at 10 million points." }] },
  { title: "Larger markers and wider lines", text: "", plots: [
    { plot: "scatter 2D anywhere", grows: "markersize", name: "scatter!, 100,000 points anywhere", text: "Large markers cost aaa the most: 9 times as long as all off at size 32. With ftbc it takes twice as long as all off." },
    { plot: "lines 2D walk", grows: "linewidth", name: "lines!, 100,000 points along a random walk", text: "The width of the line hardly matters for any setting." }] },
  { title: "Larger figures", text: "", plots: [
    { plot: "scatter 2D walk", grows: "pixels", name: "scatter!, 1 million points along a random walk", text: "The memory of msaa grows the fastest with the figure: 10 MB more than all off at 756 x 430 pixels, and 420 MB more at 5120 x 2880. ftbc takes 3 MB at the smallest size, and 135 MB at the largest." },
    { plot: "surface", grows: "pixels", name: "surface!, 1 million triangles", text: "The same for triangles. The times at the largest size are out of order, probably by chance." }] },
];
const SETTINGS = { none: "all off", aaa: "aaa", gbaa: "gbaa", fxaa: "fxaa", msaa: "msaa", ftbc: "ftbc", "aaa+ftbc": "aaa + ftbc" };
