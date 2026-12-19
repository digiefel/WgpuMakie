pub mod camera;
pub mod decimate;
pub mod inspector;
pub mod manipulate;
pub mod place;
pub mod scene;
pub mod ticks;
pub mod tiles;

pub use camera::{
    point_inside_legend, recompute_2d_axis_camera, reset_3d_scenes, CameraController,
    InteractionUpdate, PIXELS_PER_STEP, ZOOM_PER_STEP,
};
pub use decimate::{LineLod, LineView, ScatterLod};
pub use inspector::{element_data_pos, format_tooltip, project_plot_point_px, resolve_picked_sample};
pub use manipulate::{
    compute_brush, data_to_pixel, fmt_f64, grip_bbox_px, pixel_to_data, pixel_to_relative, relative_to_pixel, replace_text_mark_literal,
    text_mark_literal, BrushSummary, DirectManipController, NewMark, DragTarget, LayoutDrag, ManipOutcome,
    MarkHandleVisual, ToolMode,
};
pub use place::is_plot;
pub use scene::{
    effective_light_dir, resolve_scene_lights, space_matrices, PlotEntry, ResolvedLights,
    SceneGraph, SceneNode, SpaceMatrices,
};
pub use ticks::{format_tick_number, generate_ticks, GeneratedTicks};
pub use tiles::{Pyramid, TileKey, KEPT_TILES};
