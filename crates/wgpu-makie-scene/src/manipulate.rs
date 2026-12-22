//! Direct manipulation controller for mark handles, layout resizing, guide dragging, insets, and brushing.

use crate::camera::{apply_scale, inverse_scale, point_to_value};
use crate::place::{block_place, contains, drop_zones, is_plot, split_share, DropZones};
use crate::scene::SceneGraph;
use wgpu_makie_proto::{
    AxisMeta, BlockPlace, ClientMessage, EditorCommand, EditorDocumentSnapshot, EditorMarkSpec,
    LayoutBlockKind, LayoutBlockMeta, LayoutChange, LayoutMeta, LayoutSplitMeta, PrimitiveKind,
};

const HANDLE_HIT_PX: f64 = 10.0;
const SPLIT_HIT_PX: f64 = 7.0;
/// Width and height of the tab that moves a plot.
const GRIP_SIZE_PX: [f32; 2] = [30.0, 10.0];
const MIN_DRAG_PX: f64 = 4.0;
/// The size of the squares of the map of drop zones, in pixels of the figure.
const DROP_ZONE_STEP_PX: f32 = 3.0;
const LABEL_SNAP_PX: f64 = 24.0;

/// Corners of the panel where a dragged label snaps, as fractions of the panel.
const LABEL_CORNERS: [[f64; 2]; 4] = [[0.03, 0.97], [0.97, 0.97], [0.03, 0.03], [0.97, 0.03]];

/// The corner of the panel `vp` within snapping distance of the pointer, as fractions of the panel.
fn label_corner(vp: [f32; 4], pos_px: [f64; 2]) -> Option<[f64; 2]> {
    LABEL_CORNERS.into_iter().find(|c| {
        let p = relative_to_pixel(vp, *c);
        let (dx, dy) = (pos_px[0] - p[0] as f64, pos_px[1] - p[1] as f64);
        dx * dx + dy * dy <= LABEL_SNAP_PX * LABEL_SNAP_PX
    })
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum ToolMode {
    #[default]
    Navigate,
    Edit,
    AddText,
    AddArrow,
    AddCallout,
    AddVSpan,
    AddHSpan,
    AddRect,
    AddHLine,
    AddVLine,
    AddInset,
    Brush,
}

impl ToolMode {
    pub fn label(self) -> &'static str {
        match self {
            Self::Navigate => "Nav",
            Self::Edit => "Edit",
            Self::AddText => "Text",
            Self::AddArrow => "Arrow",
            Self::AddCallout => "Callout",
            Self::AddVSpan => "V-Span",
            Self::AddHSpan => "H-Span",
            Self::AddRect => "Rect",
            Self::AddHLine => "H-Line",
            Self::AddVLine => "V-Line",
            Self::AddInset => "Inset",
            Self::Brush => "Brush",
        }
    }
}

/// A handle of a mark line placed on screen, in bottom-left unitless Makie pixels.
/// `x` and `y` are the coordinates sent by Julia: `(value, relative)`, or `None` on an axis that the
/// handle does not move.
#[derive(Debug, Clone, PartialEq)]
pub struct MarkHandleVisual {
    pub mark_id: u32,
    pub handle: String,
    pub axis_id: u64,
    pub x: Option<(f64, bool)>,
    pub y: Option<(f64, bool)>,
    pub pos_px: [f32; 2],
}

#[derive(Debug, Clone, PartialEq)]
pub struct BrushSummary {
    pub axis_id: u64,
    pub rect_data: [f64; 4],
    pub rect_px: [f32; 4],
    pub total_points: usize,
    pub x_min: f64,
    pub x_max: f64,
    pub y_min: f64,
    pub y_max: f64,
    pub x_mean: f64,
    pub y_mean: f64,
    pub plot_indices: Vec<(u64, Vec<u32>)>,
    pub highlighted_data: Vec<[f64; 2]>,
    pub highlighted_px: Vec<[f32; 2]>,
}

#[derive(Debug, Clone)]
pub enum DragTarget {
    MarkHandle {
        mark_id: u32,
        handle: String,
        axis_id: u64,
        x: Option<(f64, bool)>,
        y: Option<(f64, bool)>,
        /// The code of a label, `T(x, y) * visual(Makie.Text, ...)`: dropped near a corner of the panel it
        /// snaps there in `rel` units, and elsewhere it takes values on the axes.
        label_code: Option<String>,
        start_px: [f64; 2],
    },
    InsetResize {
        block_id: u64,
        parent_id: u64,
        parent_bbox: [f32; 4],
        corner: u8,
        orig_bbox: [f32; 4],
        start_px: [f64; 2],
    },
    BlockMove {
        block: LayoutBlockMeta,
        start_px: [f64; 2],
    },
    LayoutSplit {
        split: LayoutSplitMeta,
        start_px: [f64; 2],
    },
    CreateShape {
        mode: ToolMode,
        axis_id: u64,
        start_px: [f64; 2],
        cur_px: [f64; 2],
    },
    BrushRect {
        axis_id: u64,
        start_px: [f64; 2],
        cur_px: [f64; 2],
    },
}

#[derive(Debug, Default)]
pub struct ManipOutcome {
    pub messages: Vec<ClientMessage>,
    pub undo_pair: Option<(EditorCommand, EditorCommand)>,
    pub selected_mark: Option<u32>,
    pub brush: Option<BrushSummary>,
    pub clear_brush: bool,
}

/// A drag that changes the layout.
#[derive(Debug, Default)]
pub struct LayoutDrag {
    /// The change that a drop makes now, or `None` where a drop changes nothing.
    pub change: Option<LayoutChange>,
    /// The dragged block, under the pointer.
    pub floating_px: Option<[f32; 4]>,
    /// The divider, as its position along the drag and the span that it covers.
    pub split_px: Option<(bool, f32, f32, f32)>,
    /// The boxes of the blocks after a change, as `(block_id, bbox_px)`: Julia's last answer.
    pub boxes: Vec<(u64, [f32; 4])>,
    /// Where the dragged block can go, made once when a block starts to move.
    pub zones: Option<DropZones>,
    /// For each place of `zones`, whether a drop there leaves every block where it is. Empty until
    /// Julia answers.
    pub unchanged: Vec<bool>,
    /// For each place of `zones`, the boxes of the blocks after a drop there. Julia lays them out
    /// all at once when the drag starts, so that the preview follows the pointer without waiting.
    /// `Inside` places depend on where the block is dropped, and Julia lays them out one at a time.
    zone_boxes: Vec<Option<Vec<(u64, [f32; 4])>>>,
    /// The question about all the places of `zones`, and the boxes of the blocks before the drag.
    zones_seq: u64,
    boxes_before: Vec<(u64, [f32; 4])>,
    /// The last change sent to Julia, and whether its answer has arrived. The next change waits for
    /// the answer, so that a fast drag does not fill the queue of Julia.
    asked: Option<LayoutChange>,
    answered: bool,
}

#[derive(Debug, Default)]
pub struct DirectManipController {
    pub active_drag: Option<DragTarget>,
    pub preview_rect_px: Option<[f32; 4]>,
    pub preview_line_px: Option<([f32; 2], [f32; 2])>,
    /// The corner where a dragged label will snap, in pixels.
    pub preview_snap_px: Option<[f32; 2]>,
    pub layout_drag: Option<LayoutDrag>,
    pub last_brush: Option<BrushSummary>,
    /// Counts the previews asked from Julia, so that an answer to an earlier drag is left out.
    preview_seq: u64,
    undo_id: u64,
}

impl LayoutDrag {
    /// Show the layout after a drop at the place of `change`, when Julia laid it out with the
    /// zones; a place where a drop leaves every block where it is makes no change. Return `false`
    /// for a place that Julia lays out on its own, inside a plot.
    fn show_zone_preview(&mut self) -> bool {
        let Some(LayoutChange::MoveBlock { place, .. }) = &self.change else { return true };
        if matches!(place, BlockPlace::Inside { .. }) {
            return false;
        }
        let index = self.zones.as_ref().and_then(|zones| zones.places.iter().position(|p| p == place));
        if let Some(i) = index {
            if self.unchanged.get(i) == Some(&true) {
                self.change = None;
            }
            self.boxes = self.zone_boxes.get(i).cloned().flatten().unwrap_or_default();
        }
        true
    }
}

impl DirectManipController {
    pub fn cancel_drag(&mut self) {
        self.active_drag = None;
        self.preview_rect_px = None;
        self.preview_line_px = None;
        self.preview_snap_px = None;
        self.layout_drag = None;
    }

    /// The kind of the pressed block when the pointer has not moved it: its release at `pos_px` is
    /// a click, such as on an entry of a legend or a point of a plot.
    pub fn clicked_block(&self, pos_px: [f64; 2]) -> Option<LayoutBlockKind> {
        match &self.active_drag {
            Some(DragTarget::BlockMove { block, start_px })
                if self.layout_drag.is_none() && !is_drag(*start_px, pos_px) =>
            {
                Some(block.kind)
            }
            _ => None,
        }
    }

    /// Ask Julia for the layout after the change that a drop makes now.
    fn ask_preview(&mut self) -> Option<ClientMessage> {
        let drag = self.layout_drag.as_mut()?;
        let change = drag.change.clone()?;
        if (drag.asked.is_some() && !drag.answered) || drag.asked.as_ref() == Some(&change) {
            return None;
        }
        drag.asked = Some(change.clone());
        drag.answered = false;
        self.preview_seq += 1;
        Some(ClientMessage::EditorCommand {
            command: EditorCommand::PreviewLayout { seq: self.preview_seq, changes: vec![change] },
        })
    }

    /// Show the layouts that Julia sent, and return the question about the place that the pointer
    /// has reached since.
    pub fn on_layout_preview(&mut self, seq: u64, layouts: Vec<Vec<(u64, [f32; 4])>>) -> Option<ClientMessage> {
        let drag = self.layout_drag.as_mut()?;
        if let Some(zones) = drag.zones.as_ref().filter(|_| seq == drag.zones_seq) {
            let mut layouts = layouts.into_iter();
            drag.zone_boxes = zones
                .places
                .iter()
                .map(|place| if matches!(place, BlockPlace::Inside { .. }) { None } else { layouts.next() })
                .collect();
            let before = &drag.boxes_before;
            let same = |boxes: &Vec<(u64, [f32; 4])>| {
                before.iter().all(|(id, b)| {
                    boxes.iter().any(|(i, a)| i == id && (0..4).all(|k| (a[k] - b[k]).abs() <= 1.0))
                })
            };
            drag.unchanged = drag.zone_boxes.iter().map(|boxes| boxes.as_ref().is_some_and(same)).collect();
            drag.show_zone_preview();
            return None;
        }
        if seq != self.preview_seq || drag.answered {
            return None;
        }
        drag.boxes = layouts.into_iter().next().unwrap_or_default();
        drag.answered = true;
        self.ask_preview()
    }

    /// Return `true` while dragging out a new arrow or callout mark.
    pub fn is_creating_arrow_like(&self) -> bool {
        matches!(
            self.active_drag,
            Some(DragTarget::CreateShape {
                mode: ToolMode::AddArrow | ToolMode::AddCallout,
                ..
            })
        )
    }

    pub fn clear_brush(&mut self) -> ClientMessage {
        let axis_id = self.last_brush.as_ref().map(|b| b.axis_id).unwrap_or(0);
        self.last_brush = None;
        self.preview_rect_px = None;
        ClientMessage::BrushSelectionChanged {
            axis_id,
            rect: None,
            plot_indices: vec![],
        }
    }

    /// Hit-test the place or the label box of a mark with a text, in bottom-left unitless
    /// pixels. Return the mark id, its text and the place on screen.
    pub fn hit_text_mark(
        &self,
        graph: &SceneGraph,
        doc_opt: Option<&EditorDocumentSnapshot>,
        pos_px: [f64; 2],
    ) -> Option<(u32, String, [f32; 2])> {
        let doc = doc_opt?;
        for h in self.compute_handles(graph, Some(doc)) {
            if h.handle != "place" {
                continue;
            }
            let Some(mark) = doc.marks.iter().find(|m| m.id == h.mark_id) else {
                continue;
            };
            let Some((_, text)) = text_mark_literal(&mark.code) else {
                continue;
            };
            let w_est = (text.len().max(4) as f64) * 8.5 + 16.0;
            if pos_px[0] >= (h.pos_px[0] as f64) - 12.0
                && pos_px[0] <= (h.pos_px[0] as f64) + w_est
                && (pos_px[1] - (h.pos_px[1] as f64)).abs() <= 18.0
            {
                return Some((mark.id, text, h.pos_px));
            }
        }
        None
    }

    /// Compute the screen-space handles of the visible marks (in bottom-left unitless Makie pixels).
    pub fn compute_handles(
        &self,
        graph: &SceneGraph,
        doc_opt: Option<&EditorDocumentSnapshot>,
    ) -> Vec<MarkHandleVisual> {
        let Some(doc) = doc_opt else {
            return Vec::new();
        };
        let mut out = Vec::new();
        for mark in doc.marks.iter().filter(|m| m.visible) {
            let Some(ax) = resolve_mark_axis(graph, mark) else {
                continue;
            };
            let Some(vp) = graph.scenes.get(&ax.data_scene_id).map(|s| s.state.viewport) else {
                continue;
            };
            for h in &mark.handles {
                // A coordinate on the axis goes through the axis scale, a relative one is a fraction
                // of the panel, and a missing one sits at the middle of the axis limits.
                let mid = [0.5 * (ax.limits[0] + ax.limits[2]), 0.5 * (ax.limits[1] + ax.limits[3])];
                let on_axis = |c: Option<(f64, bool)>, i: usize| match c {
                    Some((v, false)) => v,
                    _ => mid[i],
                };
                let Some(data_px) = data_to_pixel(ax, vp, [on_axis(h.x, 0), on_axis(h.y, 1)]) else {
                    continue;
                };
                let rel_px = relative_to_pixel(vp, [h.x.map_or(0.5, |c| c.0), h.y.map_or(0.5, |c| c.0)]);
                let is_rel = |c: Option<(f64, bool)>| c.is_some_and(|c| c.1);
                out.push(MarkHandleVisual {
                    mark_id: mark.id,
                    handle: h.name.clone(),
                    axis_id: ax.axis_id,
                    x: h.x,
                    y: h.y,
                    pos_px: [
                        if is_rel(h.x) { rel_px[0] } else { data_px[0] },
                        if is_rel(h.y) { rel_px[1] } else { data_px[1] },
                    ],
                });
            }
        }
        out
    }

    pub fn on_pointer_down(
        &mut self,
        graph: &SceneGraph,
        doc_opt: Option<&EditorDocumentSnapshot>,
        tool: ToolMode,
        pos_px: [f64; 2],
        button: u8,
    ) -> ManipOutcome {
        let mut out = ManipOutcome::default();
        if button != 0 {
            return out;
        }
        self.cancel_drag();

        if matches!(tool, ToolMode::Navigate | ToolMode::Edit) {
            // 1. Mark handles first (small targets on top).
            for h in self.compute_handles(graph, doc_opt) {
                let dx = pos_px[0] - h.pos_px[0] as f64;
                let dy = pos_px[1] - h.pos_px[1] as f64;
                if dx * dx + dy * dy <= HANDLE_HIT_PX * HANDLE_HIT_PX {
                    out.selected_mark = Some(h.mark_id);
                    let mark = doc_opt.and_then(|d| d.marks.iter().find(|m| m.id == h.mark_id));
                    let label_code = mark
                        .filter(|m| {
                            m.handles.len() == 1
                                && h.handle == "place"
                                && m.code.starts_with("T(")
                                && m.code.contains("visual(Makie.Text,")
                                && !m.code.contains("Arrows2D")
                        })
                        .map(|m| m.code.clone());
                    self.active_drag = Some(DragTarget::MarkHandle {
                        mark_id: h.mark_id,
                        handle: h.handle,
                        axis_id: h.axis_id,
                        x: h.x,
                        y: h.y,
                        label_code,
                        start_px: pos_px,
                    });
                    return out;
                }
            }

            // 2. Insets and their corners, then the other blocks, the dividers and the plots.
            if let Some(layout) = &graph.layout {
                self.active_drag = hit_layout(layout, tool, pos_px);
            }
            return out;
        }

        // Creation or Brush tools need an axis hit.
        let Some(ax) = hit_smallest_2d_axis(graph, pos_px) else {
            return out;
        };
        if tool == ToolMode::Brush {
            self.active_drag = Some(DragTarget::BrushRect {
                axis_id: ax.axis_id,
                start_px: pos_px,
                cur_px: pos_px,
            });
            self.preview_rect_px = Some([pos_px[0] as f32, pos_px[1] as f32, 0.0, 0.0]);
            return out;
        }

        if matches!(
            tool,
            ToolMode::AddText
                | ToolMode::AddArrow
                | ToolMode::AddCallout
                | ToolMode::AddVSpan
                | ToolMode::AddHSpan
                | ToolMode::AddRect
                | ToolMode::AddHLine
                | ToolMode::AddVLine
                | ToolMode::AddInset
        ) {
            self.active_drag = Some(DragTarget::CreateShape {
                mode: tool,
                axis_id: ax.axis_id,
                start_px: pos_px,
                cur_px: pos_px,
            });
        }
        out
    }

    pub fn on_pointer_move(
        &mut self,
        graph: &SceneGraph,
        _doc_opt: Option<&EditorDocumentSnapshot>,
        pos_px: [f64; 2],
    ) -> ManipOutcome {
        let mut out = ManipOutcome::default();
        let Some(drag) = self.active_drag.as_mut() else {
            return out;
        };
        match drag {
            DragTarget::MarkHandle { start_px, axis_id, label_code, .. } => {
                self.preview_line_px = Some((
                    [start_px[0] as f32, start_px[1] as f32],
                    [pos_px[0] as f32, pos_px[1] as f32],
                ));
                let vp = graph
                    .axes
                    .get(axis_id)
                    .and_then(|ax| graph.scenes.get(&ax.data_scene_id))
                    .map(|s| s.state.viewport);
                self.preview_snap_px = match (label_code.is_some(), vp) {
                    (true, Some(vp)) => label_corner(vp, pos_px).map(|c| relative_to_pixel(vp, c)),
                    _ => None,
                };
            }
            DragTarget::InsetResize { start_px, .. }
            | DragTarget::BlockMove { start_px, .. }
            | DragTarget::LayoutSplit { start_px, .. }
                if self.layout_drag.is_none() && !is_drag(*start_px, pos_px) => {}
            DragTarget::InsetResize { block_id, parent_id, parent_bbox, corner, orig_bbox, start_px } => {
                let bbox_px = resized_inset(*parent_bbox, *orig_bbox, *corner, *start_px, pos_px);
                let place = BlockPlace::Inside { target_id: *parent_id, bbox_px };
                let layout_drag = self.layout_drag.get_or_insert_default();
                layout_drag.change = Some(LayoutChange::MoveBlock { block_id: *block_id, place });
                layout_drag.floating_px = Some(bbox_px);
                out.messages.extend(self.ask_preview());
            }
            DragTarget::BlockMove { block, start_px } => {
                let [x, y, w, h] = block.bbox_px;
                let (dx, dy) = (pos_px[0] - start_px[0], pos_px[1] - start_px[1]);
                let floating = [x + dx as f32, y + dy as f32, w, h];
                let place = graph
                    .layout
                    .as_ref()
                    .and_then(|layout| block_place(layout, block, pos_px, floating));
                let layout_drag = self.layout_drag.get_or_insert_default();
                if let (None, Some(layout)) = (&layout_drag.zones, &graph.layout) {
                    // Ask Julia once for the layout after a drop in each zone.
                    let zones = drop_zones(layout, block, DROP_ZONE_STEP_PX);
                    let changes = zones
                        .places
                        .iter()
                        .filter(|place| !matches!(place, BlockPlace::Inside { .. }))
                        .map(|place| LayoutChange::MoveBlock { block_id: block.block_id, place: place.clone() })
                        .collect();
                    self.preview_seq += 1;
                    layout_drag.zones_seq = self.preview_seq;
                    layout_drag.boxes_before = layout.blocks.iter().map(|b| (b.block_id, b.bbox_px)).collect();
                    layout_drag.zones = Some(zones);
                    out.messages.push(ClientMessage::EditorCommand {
                        command: EditorCommand::PreviewLayout { seq: self.preview_seq, changes },
                    });
                }
                layout_drag.change =
                    place.map(|place| LayoutChange::MoveBlock { block_id: block.block_id, place });
                layout_drag.floating_px = Some(floating);
                if !layout_drag.show_zone_preview() {
                    out.messages.extend(self.ask_preview());
                }
            }
            DragTarget::LayoutSplit { split, .. } => {
                let (share, at) = split_share(split, pos_px[if split.is_vertical { 0 } else { 1 }]);
                let layout_drag = self.layout_drag.get_or_insert_default();
                layout_drag.change = Some(LayoutChange::ResizeSplit {
                    grid_id: split.grid_id,
                    is_vertical: split.is_vertical,
                    index: split.index,
                    share,
                });
                layout_drag.split_px = Some((split.is_vertical, at, split.span_min_px, split.span_max_px));
                out.messages.extend(self.ask_preview());
            }
            DragTarget::CreateShape {
                mode,
                start_px,
                cur_px,
                ..
            } => {
                *cur_px = pos_px;
                match *mode {
                    ToolMode::AddArrow | ToolMode::AddCallout => {
                        self.preview_line_px = Some((
                            [start_px[0] as f32, start_px[1] as f32],
                            [pos_px[0] as f32, pos_px[1] as f32],
                        ));
                    }
                    ToolMode::AddRect | ToolMode::AddInset | ToolMode::AddVSpan | ToolMode::AddHSpan => {
                        self.preview_rect_px = Some(norm_rect_px(*start_px, pos_px));
                    }
                    _ => {}
                }
            }
            DragTarget::BrushRect {
                axis_id,
                start_px,
                cur_px,
            } => {
                *cur_px = pos_px;
                let rpx = norm_rect_px(*start_px, pos_px);
                self.preview_rect_px = Some(rpx);
                if rpx[2] as f64 >= MIN_DRAG_PX && rpx[3] as f64 >= MIN_DRAG_PX {
                    if let Some(ax) = graph.axes.get(axis_id) {
                        if let Some(vp) = graph.scenes.get(&ax.data_scene_id).map(|s| s.state.viewport) {
                            if let (Some(d0), Some(d1)) = (
                                pixel_to_data(ax, vp, *start_px),
                                pixel_to_data(ax, vp, pos_px),
                            ) {
                                let rdata = [
                                    d0[0].min(d1[0]),
                                    d0[1].min(d1[1]),
                                    d0[0].max(d1[0]),
                                    d0[1].max(d1[1]),
                                ];
                                let summary = compute_brush(graph, *axis_id, rdata, rpx);
                                self.last_brush = Some(summary.clone());
                                out.brush = Some(summary);
                            }
                        }
                    }
                }
            }
        }
        out
    }

    pub fn on_pointer_up(
        &mut self,
        graph: &SceneGraph,
        doc_opt: Option<&EditorDocumentSnapshot>,
        pos_px: [f64; 2],
    ) -> ManipOutcome {
        let mut out = ManipOutcome::default();
        let Some(drag) = self.active_drag.take() else {
            return out;
        };
        self.preview_line_px = None;
        self.preview_snap_px = None;
        let layout_drag = self.layout_drag.take();

        match drag {
            DragTarget::MarkHandle {
                mark_id,
                handle,
                axis_id,
                x,
                y,
                label_code,
                start_px,
            } => {
                self.preview_rect_px = None;
                let moved = (pos_px[0] - start_px[0]).abs() > 1.0
                    || (pos_px[1] - start_px[1]).abs() > 1.0;
                if !moved {
                    return out;
                }
                let Some(ax) = graph.axes.get(&axis_id) else {
                    return out;
                };
                let Some(vp) = graph.scenes.get(&ax.data_scene_id).map(|s| s.state.viewport) else {
                    return out;
                };
                let data = pixel_to_data(ax, vp, pos_px);
                if let Some(code) = label_code {
                    let fwd = match label_corner(vp, pos_px) {
                        Some(c) => EditorCommand::MoveMark {
                            id: mark_id,
                            handle,
                            x: Some(c[0]),
                            y: Some(c[1]),
                            relative: Some(true),
                        },
                        None => {
                            let Some(d) = data else {
                                return out;
                            };
                            EditorCommand::MoveMark {
                                id: mark_id,
                                handle,
                                x: Some(d[0]),
                                y: Some(d[1]),
                                relative: Some(false),
                            }
                        }
                    };
                    let inv = EditorCommand::SetMark { id: mark_id, code };
                    out.undo_pair = Some((fwd.clone(), inv));
                    out.messages.push(ClientMessage::EditorCommand { command: fwd });
                    return out;
                }
                // Each coordinate goes back in the unit of the handle: on the axis or relative.
                let rel = pixel_to_relative(vp, pos_px);
                let in_unit = |c: Option<(f64, bool)>, i: usize| match c {
                    None => Some(None),
                    Some((_, true)) => Some(Some(rel[i])),
                    Some((_, false)) => data.map(|d| Some(d[i])),
                };
                let (Some(new_x), Some(new_y)) = (in_unit(x, 0), in_unit(y, 1)) else {
                    return out;
                };
                let fwd = EditorCommand::MoveMark {
                    id: mark_id,
                    handle: handle.clone(),
                    x: new_x,
                    y: new_y,
                    relative: None,
                };
                let inv = EditorCommand::MoveMark {
                    id: mark_id,
                    handle,
                    x: x.map(|c| c.0),
                    y: y.map(|c| c.0),
                    relative: None,
                };
                out.undo_pair = Some((fwd.clone(), inv));
                out.messages.push(ClientMessage::EditorCommand { command: fwd });
            }
            DragTarget::InsetResize { .. } | DragTarget::BlockMove { .. } | DragTarget::LayoutSplit { .. } => {
                if let Some(change) = layout_drag.and_then(|d| d.change) {
                    self.undo_id += 1;
                    let undo_id = self.undo_id;
                    let restore = EditorCommand::RestoreLayout { undo_id };
                    out.undo_pair = Some((restore.clone(), restore));
                    out.messages.push(ClientMessage::EditorCommand {
                        command: EditorCommand::ChangeLayout { undo_id, change },
                    });
                }
            }
            DragTarget::CreateShape {
                mode,
                axis_id,
                start_px,
                ..
            } => {
                self.preview_rect_px = None;
                let Some(ax) = graph.axes.get(&axis_id) else {
                    return out;
                };
                let Some(vp) = graph.scenes.get(&ax.data_scene_id).map(|s| s.state.viewport) else {
                    return out;
                };
                let in_plot = doc_opt.is_some_and(|doc| doc.has_grafico);
                if let Some(cmd) =
                    build_create_command(graph, in_plot, mode, ax, vp, start_px, pos_px)
                {
                    out.messages.push(ClientMessage::EditorCommand { command: cmd });
                }
            }
            DragTarget::BrushRect {
                axis_id,
                start_px,
                ..
            } => {
                self.preview_rect_px = None;
                let rpx = norm_rect_px(start_px, pos_px);
                if rpx[2] as f64 >= MIN_DRAG_PX && rpx[3] as f64 >= MIN_DRAG_PX {
                    if let Some(ax) = graph.axes.get(&axis_id) {
                        if let Some(vp) = graph.scenes.get(&ax.data_scene_id).map(|s| s.state.viewport) {
                            if let (Some(d0), Some(d1)) = (
                                pixel_to_data(ax, vp, start_px),
                                pixel_to_data(ax, vp, pos_px),
                            ) {
                                let rdata = [
                                    d0[0].min(d1[0]),
                                    d0[1].min(d1[1]),
                                    d0[0].max(d1[0]),
                                    d0[1].max(d1[1]),
                                ];
                                let summary = compute_brush(graph, axis_id, rdata, rpx);
                                out.messages.push(ClientMessage::BrushSelectionChanged {
                                    axis_id,
                                    rect: Some(rdata),
                                    plot_indices: summary.plot_indices.clone(),
                                });
                                self.last_brush = Some(summary.clone());
                                out.brush = Some(summary);
                                return out;
                            }
                        }
                    }
                } else {
                    self.last_brush = None;
                    out.clear_brush = true;
                    out.messages.push(ClientMessage::BrushSelectionChanged {
                        axis_id,
                        rect: None,
                        plot_indices: vec![],
                    });
                }
            }
        }
        out
    }
}

/// Convert Makie unitless bottom-left pixels into axis data coordinates (respecting scale and reversal).
pub fn pixel_to_data(axis: &AxisMeta, viewport: [f32; 4], pos_px: [f64; 2]) -> Option<[f64; 2]> {
    let w = (viewport[2] as f64).max(1.0);
    let h = (viewport[3] as f64).max(1.0);
    let mut fx = (pos_px[0] - viewport[0] as f64) / w;
    let mut fy = (pos_px[1] - viewport[1] as f64) / h;
    if axis.xreversed {
        fx = 1.0 - fx;
    }
    if axis.yreversed {
        fy = 1.0 - fy;
    }
    let sx0 = apply_scale(axis.limits[0], axis.xscale);
    let sx1 = apply_scale(axis.limits[2], axis.xscale);
    let sy0 = apply_scale(axis.limits[1], axis.yscale);
    let sy1 = apply_scale(axis.limits[3], axis.yscale);
    if !sx0.is_finite() || !sx1.is_finite() || !sy0.is_finite() || !sy1.is_finite() {
        return None;
    }
    let dx = inverse_scale(sx0 + fx * (sx1 - sx0), axis.xscale);
    let dy = inverse_scale(sy0 + fy * (sy1 - sy0), axis.yscale);
    if dx.is_finite() && dy.is_finite() {
        Some([dx, dy])
    } else {
        None
    }
}

/// Convert axis data coordinates into Makie unitless bottom-left pixels.
pub fn data_to_pixel(axis: &AxisMeta, viewport: [f32; 4], data_xy: [f64; 2]) -> Option<[f32; 2]> {
    let sx = apply_scale(data_xy[0], axis.xscale);
    let sy = apply_scale(data_xy[1], axis.yscale);
    let sx0 = apply_scale(axis.limits[0], axis.xscale);
    let sx1 = apply_scale(axis.limits[2], axis.xscale);
    let sy0 = apply_scale(axis.limits[1], axis.yscale);
    let sy1 = apply_scale(axis.limits[3], axis.yscale);
    let rx = sx1 - sx0;
    let ry = sy1 - sy0;
    if !sx.is_finite()
        || !sy.is_finite()
        || !rx.is_finite()
        || !ry.is_finite()
        || rx.abs() < 1e-18
        || ry.abs() < 1e-18
    {
        return None;
    }
    let mut fx = (sx - sx0) / rx;
    let mut fy = (sy - sy0) / ry;
    if axis.xreversed {
        fx = 1.0 - fx;
    }
    if axis.yreversed {
        fy = 1.0 - fy;
    }
    Some([
        viewport[0] + (fx as f32) * viewport[2],
        viewport[1] + (fy as f32) * viewport[3],
    ])
}

/// Convert bottom-left pixels into normalized `[0, 1]` viewport-relative coordinates.
pub fn pixel_to_relative(viewport: [f32; 4], pos_px: [f64; 2]) -> [f64; 2] {
    [
        (pos_px[0] - viewport[0] as f64) / (viewport[2] as f64).max(1.0),
        (pos_px[1] - viewport[1] as f64) / (viewport[3] as f64).max(1.0),
    ]
}

/// Convert `[0, 1]` viewport-relative coordinates into bottom-left pixels.
pub fn relative_to_pixel(viewport: [f32; 4], rel_xy: [f64; 2]) -> [f32; 2] {
    [
        viewport[0] + (rel_xy[0] as f32) * viewport[2],
        viewport[1] + (rel_xy[1] as f32) * viewport[3],
    ]
}

/// Compute brush statistics and selected vertex indices for an axis rectangle in data space.
pub fn compute_brush(
    graph: &SceneGraph,
    axis_id: u64,
    rect_data: [f64; 4],
    rect_px: [f32; 4],
) -> BrushSummary {
    let mut plot_indices = Vec::new();
    let mut highlighted_data = Vec::new();
    let mut highlighted_px = Vec::new();
    let mut count = 0usize;
    let mut x_min = f64::INFINITY;
    let mut x_max = f64::NEG_INFINITY;
    let mut y_min = f64::INFINITY;
    let mut y_max = f64::NEG_INFINITY;
    let mut x_sum = 0.0f64;
    let mut y_sum = 0.0f64;

    if let Some(ax) = graph.axes.get(&axis_id) {
        if let Some(vp) = graph.scenes.get(&ax.data_scene_id).map(|s| s.state.viewport) {
            for &pid in &graph.plot_order {
                let Some(entry) = graph.plots.get(&pid) else {
                    continue;
                };
                if entry.payload.scene_id != ax.data_scene_id
                    || !entry.payload.visible
                    || !entry.payload.inspectable
                {
                    continue;
                }
                let buf = match &entry.payload.primitive {
                    PrimitiveKind::Scatter(s) => &s.positions,
                    PrimitiveKind::Lines(l) if !l.is_segments => &l.positions,
                    _ => continue,
                };
                let Ok(floats) = buf.as_f32() else {
                    continue;
                };
                let mut hit_idx = Vec::new();
                let n = floats.len() / 3;
                for i in 0..n {
                    let tx = floats[i * 3] as f64;
                    let ty = floats[i * 3 + 1] as f64;
                    let dx = point_to_value(ax, 0, tx);
                    let dy = point_to_value(ax, 1, ty);
                    if dx >= rect_data[0]
                        && dx <= rect_data[2]
                        && dy >= rect_data[1]
                        && dy <= rect_data[3]
                    {
                        hit_idx.push(i as u32);
                        count += 1;
                        x_min = x_min.min(dx);
                        x_max = x_max.max(dx);
                        y_min = y_min.min(dy);
                        y_max = y_max.max(dy);
                        x_sum += dx;
                        y_sum += dy;
                        if highlighted_data.len() < 2048 {
                            highlighted_data.push([dx, dy]);
                            if let Some(px) = data_to_pixel(ax, vp, [dx, dy]) {
                                highlighted_px.push(px);
                            }
                        }
                    }
                }
                if !hit_idx.is_empty() {
                    plot_indices.push((pid, hit_idx));
                }
            }
        }
    }

    let (x_mean, y_mean) = if count > 0 {
        (x_sum / count as f64, y_sum / count as f64)
    } else {
        (0.0, 0.0)
    };
    BrushSummary {
        axis_id,
        rect_data,
        rect_px,
        total_points: count,
        x_min: if count > 0 { x_min } else { 0.0 },
        x_max: if count > 0 { x_max } else { 0.0 },
        y_min: if count > 0 { y_min } else { 0.0 },
        y_max: if count > 0 { y_max } else { 0.0 },
        x_mean,
        y_mean,
        plot_indices,
        highlighted_data,
        highlighted_px,
    }
}

fn inside_bbox(pos_px: [f64; 2], bbox: [f32; 4]) -> bool {
    pos_px[0] >= bbox[0] as f64
        && pos_px[0] <= (bbox[0] + bbox[2]) as f64
        && pos_px[1] >= bbox[1] as f64
        && pos_px[1] <= (bbox[1] + bbox[3]) as f64
}

fn hit_smallest_2d_axis<'a>(graph: &'a SceneGraph, pos_px: [f64; 2]) -> Option<&'a AxisMeta> {
    let mut best: Option<(f32, &'a AxisMeta)> = None;
    for ax in graph.axes.values() {
        let Some(scene) = graph.scenes.get(&ax.data_scene_id) else {
            continue;
        };
        if scene.state.visible && inside_bbox(pos_px, scene.state.viewport) {
            let area = scene.state.viewport[2] * scene.state.viewport[3];
            if best.is_none_or(|(ba, _)| area < ba) {
                best = Some((area, ax));
            }
        }
    }
    best.map(|(_, ax)| ax)
}

fn resolve_mark_axis<'a>(graph: &'a SceneGraph, mark: &EditorMarkSpec) -> Option<&'a AxisMeta> {
    if let Some(id) = mark.axis_id {
        if let Some(ax) = graph.axes.get(&id) {
            return Some(ax);
        }
    }
    let mut ids: Vec<u64> = graph.axes.keys().copied().collect();
    ids.sort_unstable();
    ids.first().and_then(|id| graph.axes.get(id))
}

/// Find the text in the mark code `code`: the string of `text = "…"`.
/// Return its byte range, quotes included, and its text with `\"`, `\\` and `\$` unescaped.
pub fn text_mark_literal(code: &str) -> Option<(std::ops::Range<usize>, String)> {
    let open = code.find("text = \"")? + "text = ".len();
    let mut text = String::new();
    let mut chars = code[open + 1..].char_indices();
    while let Some((i, c)) = chars.next() {
        match c {
            '"' => return Some((open..open + 1 + i + 1, text)),
            '\\' => match chars.next()? {
                (_, e @ ('"' | '\\' | '$')) => text.push(e),
                (_, e) => {
                    text.push('\\');
                    text.push(e);
                }
            },
            _ => text.push(c),
        }
    }
    None
}

/// Replace the text in the mark code `code`, such as that of `text = "…"`, with `text`.
pub fn replace_text_mark_literal(code: &str, text: &str) -> Option<String> {
    let (range, _) = text_mark_literal(code)?;
    Some(format!("{}{}{}", &code[..range.start], quoted(text), &code[range.end..]))
}

/// `text` as a string of Julia code.
fn quoted(text: &str) -> String {
    let escaped = text.replace('\\', "\\\\").replace('"', "\\\"").replace('$', "\\$");
    format!("\"{escaped}\"")
}

fn is_drag(start_px: [f64; 2], pos_px: [f64; 2]) -> bool {
    (pos_px[0] - start_px[0]).hypot(pos_px[1] - start_px[1]) >= MIN_DRAG_PX
}

/// The box of the tab that moves a plot: centered on the top edge of the plot, and inside the
/// figure. The box of a plot is its area inside the spines, so the tab keeps its place when the
/// spines are hidden.
pub fn grip_bbox_px(layout: &LayoutMeta, block: &LayoutBlockMeta) -> [f32; 4] {
    let [x, y, w, h] = block.bbox_px;
    let [tab_w, tab_h] = GRIP_SIZE_PX;
    let bottom = (y + h - tab_h / 2.0).min(layout.figure_size[1] - tab_h);
    [x + (w - tab_w) / 2.0, bottom, tab_w, tab_h]
}

/// What a press at `pos_px` drags: an inset by a corner or whole, another block, a divider, or
/// a plot. A plot moves by its tab, and with the Edit tool by any point, because a drag in a plot
/// otherwise zooms.
fn hit_layout(layout: &LayoutMeta, tool: ToolMode, pos_px: [f64; 2]) -> Option<DragTarget> {
    let start_px = pos_px;
    let movable = || layout.blocks.iter().filter(|b| b.movable);
    let near = |p: [f32; 2], radius: f64| {
        (pos_px[0] - p[0] as f64).hypot(pos_px[1] - p[1] as f64) <= radius
    };
    let insets = || movable().filter(|b| b.kind == LayoutBlockKind::Inset);
    for block in insets() {
        let parent = layout.blocks.iter().find(|b| Some(b.block_id) == block.parent_id);
        let [x, y, w, h] = block.bbox_px;
        let corners = [[x, y], [x + w, y], [x + w, y + h], [x, y + h]];
        let corner = corners.into_iter().position(|c| near(c, HANDLE_HIT_PX));
        if let (Some(parent), Some(corner)) = (parent, corner) {
            return Some(DragTarget::InsetResize {
                block_id: block.block_id,
                parent_id: parent.block_id,
                parent_bbox: parent.bbox_px,
                corner: corner as u8,
                orig_bbox: block.bbox_px,
                start_px,
            });
        }
    }
    let grabbed = |b: &&LayoutBlockMeta| contains(b.bbox_px, pos_px);
    let others = || movable().filter(|b| !is_plot(b) && b.kind != LayoutBlockKind::Inset);
    let grip = || movable().find(|b| is_plot(b) && contains(grip_bbox_px(layout, b), pos_px));
    if let Some(block) = insets().find(grabbed).or_else(|| others().find(grabbed)).or_else(grip) {
        return Some(DragTarget::BlockMove { block: block.clone(), start_px });
    }
    let split = layout.splits.iter().find(|sp| {
        let (across, along) = if sp.is_vertical { (0, 1) } else { (1, 0) };
        (pos_px[across] - sp.pos_px as f64).abs() <= SPLIT_HIT_PX
            && (sp.span_min_px as f64..=sp.span_max_px as f64).contains(&pos_px[along])
    });
    if let Some(split) = split {
        return Some(DragTarget::LayoutSplit { split: split.clone(), start_px });
    }
    movable()
        .find(|b| tool == ToolMode::Edit && is_plot(b) && grabbed(b))
        .map(|block| DragTarget::BlockMove { block: block.clone(), start_px })
}

/// The box of an inset after a drag of one of its corners. It stays inside its plot.
fn resized_inset(
    parent: [f32; 4],
    orig: [f32; 4],
    corner: u8,
    start_px: [f64; 2],
    pos_px: [f64; 2],
) -> [f32; 4] {
    let moves_stop = [corner == 1 || corner == 2, corner == 2 || corner == 3];
    let mut bbox = orig;
    for i in 0..2 {
        let delta = (pos_px[i] - start_px[i]) as f32;
        let min_size = 0.1 * parent[i + 2];
        let (mut start, mut stop) = (orig[i], orig[i] + orig[i + 2]);
        if moves_stop[i] {
            stop = (stop + delta).min(parent[i] + parent[i + 2]).max(start + min_size);
        } else {
            start = (start + delta).max(parent[i]).min(stop - min_size);
        }
        (bbox[i], bbox[i + 2]) = (start, stop - start);
    }
    bbox
}

fn norm_rect_px(p0: [f64; 2], p1: [f64; 2]) -> [f32; 4] {
    let x0 = p0[0].min(p1[0]) as f32;
    let y0 = p0[1].min(p1[1]) as f32;
    let w = (p1[0] - p0[0]).abs() as f32;
    let h = (p1[1] - p0[1]).abs() as f32;
    [x0, y0, w, h]
}

/// Write a number for plot code with six significant digits, as Julia rounds a dragged handle, so
/// that a value such as `2.5e-9` on an axis of currents stays exact.
pub fn fmt_f64(v: f64) -> String {
    if v == 0.0 || !v.is_finite() {
        return "0".into();
    }
    let decimals = 5 - v.abs().log10().floor() as i32;
    if (0..=12).contains(&decimals) {
        let s = format!("{:.*}", decimals as usize, v);
        let s = s.trim_end_matches('0').trim_end_matches('.');
        return if s == "-0" { "0".into() } else { s.into() };
    }
    if decimals < 0 && v.abs() < 1e15 {
        return format!("{}", v.round());
    }
    let s = format!("{:.5e}", v);
    let (mantissa, exponent) = s.split_once('e').unwrap_or((&s, "0"));
    format!("{}e{}", mantissa.trim_end_matches('0').trim_end_matches('.'), exponent)
}

/// Pick a clean default `[xmin, xmax, ymin, ymax]` placement box for a new zoom inset,
/// avoiding overlap with any upper-right docked or inside `Legend`.
pub fn default_inset_bbox(graph: &SceneGraph, axis_id: Option<u64>) -> [f64; 4] {
    let top_right = [0.56, 0.95, 0.56, 0.95];
    let Some(layout) = &graph.layout else {
        return top_right;
    };
    let target_ax = axis_id
        .and_then(|id| graph.axes.get(&id))
        .or_else(|| graph.axes.values().next());
    let Some(ax) = target_ax else {
        return top_right;
    };
    let Some(vp) = graph.scenes.get(&ax.data_scene_id).map(|s| s.state.viewport) else {
        return top_right;
    };
    let rx0 = vp[0] as f64 + top_right[0] * vp[2] as f64;
    let rx1 = vp[0] as f64 + top_right[1] * vp[2] as f64;
    let ry0 = vp[1] as f64 + top_right[2] * vp[3] as f64;
    let ry1 = vp[1] as f64 + top_right[3] * vp[3] as f64;
    let overlaps_legend = layout.blocks.iter().any(|b| {
        if b.kind != LayoutBlockKind::Legend {
            return false;
        }
        let lx0 = b.bbox_px[0] as f64;
        let lx1 = lx0 + b.bbox_px[2] as f64;
        let ly0 = b.bbox_px[1] as f64;
        let ly1 = ly0 + b.bbox_px[3] as f64;
        lx0 < rx1 && lx1 > rx0 && ly0 < ry1 && ly1 > ry0
    });
    if overlaps_legend {
        [0.06, 0.45, 0.56, 0.95]
    } else {
        top_right
    }
}

/// A mark to add, at places on the axes.
pub enum NewMark<'a> {
    Text([f64; 2], &'a str),
    Arrow([f64; 2], [f64; 2]),
    /// The place of the text, the point of the arrow and the text.
    Callout([f64; 2], [f64; 2], &'a str),
    VSpan(f64, f64),
    HSpan(f64, f64),
    /// Two opposite corners.
    Rect([f64; 2], [f64; 2]),
    HLine(f64),
    VLine(f64),
}

impl NewMark<'_> {
    /// The line that draws the mark: a line of an `@plot` if the figure has one (`in_plot`), and
    /// a Makie call otherwise.
    pub fn code(&self, in_plot: bool) -> String {
        let f = fmt_f64;
        let arrow = "labelspace = :data, style = Ann.Styles.LineArrow()";
        match *self {
            Self::Text([x, y], text) if in_plot => {
                format!("T({}, {}) * visual(Makie.Text, 0, 0; text = {})", f(x), f(y), quoted(text))
            }
            Self::Text([x, y], text) => {
                format!("text!(ax, {}, {}; text = {})", f(x), f(y), quoted(text))
            }
            Self::Arrow([x0, y0], [x1, y1]) if in_plot => {
                // `R(0) *` makes the arrow a mark, whose two ends the editor shows and drags.
                format!("R(0) * visual(Arrows2D, {}, {}, {}, {})", f(x0), f(y0), f(x1 - x0), f(y1 - y0))
            }
            Self::Arrow([x0, y0], [x1, y1]) => {
                format!("annotation!(ax, {}, {}, {}, {}; {arrow})", f(x0), f(y0), f(x1), f(y1))
            }
            Self::Callout([x0, y0], [x1, y1], text) if in_plot => format!(
                "T({}, {}) * (visual(Makie.Text, 0, 0; text = {}) + visual(Arrows2D, 0, 0, {}, {}))",
                f(x0),
                f(y0),
                quoted(text),
                f(x1 - x0),
                f(y1 - y0)
            ),
            Self::Callout([x0, y0], [x1, y1], text) => format!(
                "annotation!(ax, {}, {}, {}, {}; text = {}, {arrow})",
                f(x0),
                f(y0),
                f(x1),
                f(y1),
                quoted(text)
            ),
            Self::VSpan(a, b) | Self::HSpan(a, b) => {
                let name = if matches!(self, Self::VSpan(..)) { ("VSpan", "vspan!") } else { ("HSpan", "hspan!") };
                let (lo, hi) = (f(a.min(b)), f(a.max(b)));
                if in_plot {
                    format!("visual({}, {lo}, {hi}; color = (:gray50, 0.2))", name.0)
                } else {
                    format!("{}(ax, {lo}, {hi}; color = (:gray50, 0.2))", name.1)
                }
            }
            // TODO: resize handles for a rectangle
            Self::Rect([x0, y0], [x1, y1]) => {
                let (w, h) = (f((x1 - x0).abs()), f((y1 - y0).abs()));
                if in_plot {
                    let (x, y) = (f(0.5 * (x0 + x1)), f(0.5 * (y0 + y1)));
                    format!("T({x}, {y}) * visual(RectMark; w = {w}, h = {h}, color = (:gray50, 0.2))")
                } else {
                    let (x, y) = (f(x0.min(x1)), f(y0.min(y1)));
                    format!("poly!(ax, Rect2d({x}, {y}, {w}, {h}); color = (:gray50, 0.2))")
                }
            }
            Self::HLine(y) if in_plot => format!("visual(HLines, {})", f(y)),
            Self::HLine(y) => format!("hlines!(ax, {})", f(y)),
            Self::VLine(x) if in_plot => format!("visual(VLines, {})", f(x)),
            Self::VLine(x) => format!("vlines!(ax, {})", f(x)),
        }
    }
}

fn build_create_command(
    graph: &SceneGraph,
    in_plot: bool,
    mode: ToolMode,
    ax: &AxisMeta,
    vp: [f32; 4],
    start_px: [f64; 2],
    end_px: [f64; 2],
) -> Option<EditorCommand> {
    let d0 = pixel_to_data(ax, vp, start_px)?;
    let d1 = pixel_to_data(ax, vp, end_px)?;
    let dx_px = (end_px[0] - start_px[0]).abs();
    let dy_px = (end_px[1] - start_px[1]).abs();
    let has_drag = dx_px >= MIN_DRAG_PX || dy_px >= MIN_DRAG_PX;
    let aid = Some(ax.axis_id);

    let mark = |mark: NewMark| Some(EditorCommand::AddMark { axis_id: aid, code: mark.code(in_plot) });

    match mode {
        ToolMode::AddText => mark(NewMark::Text(d1, "Note")),
        ToolMode::AddHLine => mark(NewMark::HLine(d1[1])),
        ToolMode::AddVLine => mark(NewMark::VLine(d1[0])),
        ToolMode::AddArrow if has_drag => mark(NewMark::Arrow(d0, d1)),
        // The text sits at the drag start and the arrow points to the release.
        ToolMode::AddCallout if has_drag => mark(NewMark::Callout(d0, d1, "Callout")),
        ToolMode::AddVSpan if has_drag => mark(NewMark::VSpan(d0[0], d1[0])),
        ToolMode::AddHSpan if has_drag => mark(NewMark::HSpan(d0[1], d1[1])),
        ToolMode::AddRect if has_drag => mark(NewMark::Rect(d0, d1)),
        ToolMode::AddInset => {
            if !has_drag {
                return None;
            }
            let xlimits = Some([d0[0].min(d1[0]), d0[0].max(d1[0])]);
            let ylimits = Some([d0[1].min(d1[1]), d0[1].max(d1[1])]);
            Some(EditorCommand::AddInset {
                axis_id: aid,
                bbox: default_inset_bbox(graph, aid),
                xlimits,
                ylimits,
            })
        }
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use wgpu_makie_proto::{
        AxisScale, CameraState, ColorSource, CoordSpace, EditorInsetSpec,
        LightState, PlotPayload, ScatterData, ScalarOrBuffer,
        SceneState, ServerMessage, TypedBuffer,
    };

    fn test_axis(xscale: AxisScale, limits: [f64; 4], xreversed: bool) -> AxisMeta {
        AxisMeta {
            axis_id: 10,
            data_scene_id: 1,
            block_scene_id: 1,
            limits,
            reset_limits: limits,
            xscale,
            yscale: AxisScale::Linear,
            xreversed,
            yreversed: false,
            rescaling: Default::default(),
            protrusions: [30.0, 10.0, 30.0, 20.0],
            xaxis_top: false,
            yaxis_right: false,
            linked_x: vec![],
            linked_y: vec![],
            makie_tick_plot_ids: vec![],
            custom_xticks: false,
            custom_yticks: false,
            xlabel: "x".into(),
            ylabel: "y".into(),
            title: "t".into(),
            decorations: Default::default(),
        }
    }

    fn test_scene_graph() -> (SceneGraph, EditorDocumentSnapshot) {
        let mut g = SceneGraph::default();
        g.apply(ServerMessage::UpsertScene {
            scene: SceneState {
                id: 1,
                parent: None,
                viewport: [50.0, 50.0, 400.0, 300.0],
                background: [1.0, 1.0, 1.0, 1.0],
                clear: true,
                visible: true,
                z: 0.0,
                scroll: [0.0; 2],
                scroll_area: None,
                camera: CameraState {
                    view: [0.0; 16],
                    projection: [0.0; 16],
                    projectionview: [0.0; 16],
                    eyeposition: [0.0, 0.0, 1.0],
                    resolution: [400.0, 300.0],
                    is_3d: false,
                    lookat: [0.0; 3],
                    upvector: [0.0, 1.0, 0.0],
                    fov: 45.0,
                    near: -1.0,
                    far: 1.0,
                },
                lights: LightState {
                    ambient: [0.3; 3],
                    dir_color: [0.8; 3],
                    dir_direction: [1.0; 3],
                    camera_relative: false,
                    dir_lights: vec![],
                    point_lights: vec![],
                },
            },
        });
        g.apply(ServerMessage::UpsertAxisMeta {
            axis: test_axis(AxisScale::Linear, [0.0, 0.0, 10.0, 10.0], false),
        });
        g.apply(ServerMessage::UpsertPlot {
            plot: PlotPayload {
                id: 77,
                scene_id: 1,
                z_order: 1,
                visible: true,
                inspectable: true,
                overdraw: false,
                transparency: false,
                depth_shift: 0.0,
                space: CoordSpace::Data,
                markerspace: CoordSpace::Pixel,
                model: [
                    1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0,
                ],
                world_normal_matrix: [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0],
                clip_planes: vec![],
                primitive: PrimitiveKind::Scatter(ScatterData {
                    positions: TypedBuffer::from_f32(&[
                        2.0, 2.0, 0.0, 3.0, 4.0, 0.0, 8.0, 8.0, 0.0,
                    ]),
                    colors: ColorSource::Uniform { rgba: [0.1; 4] },
                    quad_scale: ScalarOrBuffer::Scalar2([8.0, 8.0]),
                    quad_offset: ScalarOrBuffer::Scalar2([-4.0, -4.0]),
                    marker_offset: ScalarOrBuffer::Scalar3([0.0; 3]),
                    rotation: ScalarOrBuffer::Scalar4([0.0, 0.0, 0.0, 1.0]),
                    sdf_uv: ScalarOrBuffer::Scalar4([0.0, 0.0, 1.0, 1.0]),
                    sdf_shape: 0,
                    strokewidth: 0.0,
                    strokecolor: ColorSource::Uniform { rgba: [0.0; 4] },
                    glowwidth: 0.0,
                    glowcolor: [0.0; 4],
                    billboard: false,
                    transform_marker: false,
                    f32c_scale: [1.0; 3],
                    colormap: None,
                }),
                inspector: None,
            },
        });
        g.apply(ServerMessage::UpsertLayoutMeta {
            layout: LayoutMeta {
                figure_size: [900.0, 400.0],
                blocks: vec![
                    LayoutBlockMeta {
                        block_id: 10,
                        kind: LayoutBlockKind::Axis,
                        bbox_px: [50.0, 50.0, 400.0, 300.0],
                        parent_id: None,
                        scene_id: Some(1),
                        is_vertical: false,
                        movable: true,
                    },
                    LayoutBlockMeta {
                        block_id: 99,
                        kind: LayoutBlockKind::Legend,
                        bbox_px: [780.0, 160.0, 100.0, 80.0],
                        parent_id: None,
                        scene_id: None,
                        is_vertical: true,
                        movable: true,
                    },
                    LayoutBlockMeta {
                        block_id: 11,
                        kind: LayoutBlockKind::Inset,
                        bbox_px: [274.0, 218.0, 156.0, 117.0],
                        parent_id: Some(10),
                        scene_id: None,
                        is_vertical: false,
                        movable: true,
                    },
                ],
                splits: vec![LayoutSplitMeta {
                    grid_id: 7,
                    is_vertical: true,
                    index: 1,
                    start_px: 50.0,
                    pos_px: 455.0,
                    stop_px: 860.0,
                    gap_px: 10.0,
                    span_min_px: 50.0,
                    span_max_px: 350.0,
                }],
            },
        });
        let doc = EditorDocumentSnapshot {
            revision: 1,
            has_grafico: true,
            available_columns: vec!["x".into(), "y".into()],
            columns: Vec::new(),
            header_data_expr: None,
            header_mapping: vec![],
            layers: vec![],
            scales: vec![],
            coords: vec![],
            legend: vec![],
            theme: None,
            inspector: None,
            marks: vec![EditorMarkSpec {
                id: 1,
                code: "T(5, 5) * visual(Makie.Text, 0, 0; text = \"Hello\")".into(),
                visible: true,
                axis_id: Some(10),
                handles: vec![wgpu_makie_proto::EditorMarkHandle {
                    name: "place".into(),
                    x: Some((5.0, false)),
                    y: Some((5.0, false)),
                }],
            }],
            insets: vec![EditorInsetSpec {
                id: 1,
                visible: true,
                bbox: [0.56, 0.95, 0.56, 0.95],
                xlimits: Some([1.0, 4.0]),
                ylimits: Some([1.0, 5.0]),
                kwargs: vec![],
            }],
            layout_settings: vec![],
            colorbar: vec![],
            code: String::new(),
            error: None,
        };
        (g, doc)
    }

    #[test]
    fn coordinate_roundtrip_linear_log_and_reversed() {
        let vp = [50.0f32, 50.0, 400.0, 300.0];
        let ax_lin = test_axis(AxisScale::Linear, [0.0, 0.0, 10.0, 10.0], true);
        let px = data_to_pixel(&ax_lin, vp, [2.5, 5.0]).unwrap();
        // x reversed -> x=2.5 is 75% across width
        assert!((px[0] - 350.0).abs() < 1e-3);
        assert!((px[1] - 200.0).abs() < 1e-3);
        let d = pixel_to_data(&ax_lin, vp, [px[0] as f64, px[1] as f64]).unwrap();
        assert!((d[0] - 2.5).abs() < 1e-6 && (d[1] - 5.0).abs() < 1e-6);

        let ax_log = test_axis(AxisScale::Log10, [1.0, 0.0, 100.0, 10.0], false);
        let px_log = data_to_pixel(&ax_log, vp, [10.0, 5.0]).unwrap();
        assert!((px_log[0] - 250.0).abs() < 1e-3);
        let d_log = pixel_to_data(&ax_log, vp, [px_log[0] as f64, px_log[1] as f64]).unwrap();
        assert!((d_log[0] - 10.0).abs() < 1e-6);
    }

    #[test]
    fn drag_mark_split_legend_and_brush() {
        let (g, doc) = test_scene_graph();
        let mut ctrl = DirectManipController::default();

        // 1. Mark handle hit & move at center (250, 200)
        let down = ctrl.on_pointer_down(&g, Some(&doc), ToolMode::Edit, [250.0, 200.0], 0);
        assert_eq!(down.selected_mark, Some(1));
        ctrl.on_pointer_move(&g, Some(&doc), [330.0, 260.0]);
        let up = ctrl.on_pointer_up(&g, Some(&doc), [330.0, 260.0]);
        assert!(matches!(
            up.messages.first(),
            Some(ClientMessage::EditorCommand {
                command: EditorCommand::MoveMark { id: 1, .. }
            })
        ));
        assert!(up.undo_pair.is_some());

        // 2. A legend dragged into the plot: Julia gets one question about all the places beside
        // blocks, then one question about its place inside the plot at a time, then the change, and
        // undo restores the layout before it.
        ctrl.on_pointer_down(&g, Some(&doc), ToolMode::Edit, [820.0, 200.0], 0);
        assert_eq!(ctrl.clicked_block([821.0, 200.0]), Some(LayoutBlockKind::Legend));
        let asked = ctrl.on_pointer_move(&g, Some(&doc), [150.0, 280.0]);
        let [
            ClientMessage::EditorCommand { command: EditorCommand::PreviewLayout { .. } },
            ClientMessage::EditorCommand { command: EditorCommand::PreviewLayout { seq, changes } },
        ] = &asked.messages[..]
        else {
            panic!("expected two questions about the layout, got {:?}", asked.messages);
        };
        assert!(matches!(changes[..], [LayoutChange::MoveBlock { place: BlockPlace::Inside { .. }, .. }]));
        assert!(ctrl.on_pointer_move(&g, Some(&doc), [160.0, 280.0]).messages.is_empty());
        assert!(ctrl.on_layout_preview(*seq, vec![vec![(99, [110.0, 240.0, 100.0, 80.0])]]).is_some());
        assert_eq!(ctrl.layout_drag.as_ref().unwrap().boxes.len(), 1);
        let leg_up = ctrl.on_pointer_up(&g, Some(&doc), [160.0, 280.0]);
        assert!(ctrl.layout_drag.is_none());
        assert!(matches!(
            leg_up.messages.first(),
            Some(ClientMessage::EditorCommand {
                command: EditorCommand::ChangeLayout {
                    undo_id: 1,
                    change: LayoutChange::MoveBlock {
                        block_id: 99,
                        place: BlockPlace::Inside { target_id: 10, .. },
                    },
                }
            })
        ));
        let restore = EditorCommand::RestoreLayout { undo_id: 1 };
        assert_eq!(leg_up.undo_pair, Some((restore.clone(), restore)));

        // 3. A drag of the divider, and of a corner of the inset
        ctrl.on_pointer_down(&g, Some(&doc), ToolMode::Navigate, [455.0, 200.0], 0);
        ctrl.on_pointer_move(&g, Some(&doc), [500.0, 200.0]);
        let sp_up = ctrl.on_pointer_up(&g, Some(&doc), [500.0, 200.0]);
        assert!(matches!(
            sp_up.messages.first(),
            Some(ClientMessage::EditorCommand {
                command: EditorCommand::ChangeLayout {
                    change: LayoutChange::ResizeSplit { grid_id: 7, is_vertical: true, index: 1, .. },
                    ..
                }
            })
        ));
        ctrl.on_pointer_down(&g, Some(&doc), ToolMode::Navigate, [274.0, 218.0], 0);
        ctrl.on_pointer_move(&g, Some(&doc), [254.0, 198.0]);
        let inset_up = ctrl.on_pointer_up(&g, Some(&doc), [254.0, 198.0]);
        assert!(matches!(
            inset_up.messages.first(),
            Some(ClientMessage::EditorCommand {
                command: EditorCommand::ChangeLayout {
                    change: LayoutChange::MoveBlock {
                        block_id: 11,
                        place: BlockPlace::Inside { target_id: 10, bbox_px: [254.0, 198.0, 176.0, 137.0] },
                    },
                    ..
                }
            })
        ));

        // A drag inside a plot moves it only with the Edit tool; its tab moves it with both.
        ctrl.on_pointer_down(&g, Some(&doc), ToolMode::Navigate, [100.0, 100.0], 0);
        assert!(ctrl.active_drag.is_none());
        ctrl.on_pointer_down(&g, Some(&doc), ToolMode::Navigate, [250.0, 350.0], 0);
        assert!(matches!(ctrl.active_drag, Some(DragTarget::BlockMove { .. })));
        ctrl.on_pointer_down(&g, Some(&doc), ToolMode::Edit, [100.0, 100.0], 0);
        assert!(matches!(ctrl.active_drag, Some(DragTarget::BlockMove { .. })));
        ctrl.cancel_drag();

        // 4. Create arrow
        ctrl.on_pointer_down(&g, Some(&doc), ToolMode::AddArrow, [100.0, 100.0], 0);
        ctrl.on_pointer_move(&g, Some(&doc), [250.0, 200.0]);
        assert!(ctrl.is_creating_arrow_like());
        let ar_up = ctrl.on_pointer_up(&g, Some(&doc), [250.0, 200.0]);
        assert!(!ctrl.is_creating_arrow_like());
        assert!(matches!(
            ar_up.messages.first(),
            Some(ClientMessage::EditorCommand {
                command: EditorCommand::AddMark { code, .. }
            }) if code.starts_with("R(0) * visual(Arrows2D, ")
        ));

        // 4b. Callout requires a drag and places text at drag start and arrowhead at drag release
        ctrl.on_pointer_down(&g, Some(&doc), ToolMode::AddCallout, [100.0, 100.0], 0);
        assert!(ctrl.is_creating_arrow_like());
        let callout_click = ctrl.on_pointer_up(&g, Some(&doc), [101.0, 101.0]);
        assert!(callout_click.messages.is_empty());

        ctrl.on_pointer_down(&g, Some(&doc), ToolMode::AddCallout, [100.0, 100.0], 0);
        ctrl.on_pointer_move(&g, Some(&doc), [250.0, 200.0]);
        let callout_up = ctrl.on_pointer_up(&g, Some(&doc), [250.0, 200.0]);
        let start_data = pixel_to_data(&g.axes[&10], g.scenes[&1].state.viewport, [100.0, 100.0]).unwrap();
        let end_data = pixel_to_data(&g.axes[&10], g.scenes[&1].state.viewport, [250.0, 200.0]).unwrap();
        match callout_up.messages.first() {
            Some(ClientMessage::EditorCommand {
                command: EditorCommand::AddMark { code, .. },
            }) => {
                let nums: Vec<f64> = code
                    .split(|c: char| !(c.is_ascii_digit() || c == '.' || c == '-'))
                    .filter_map(|t| t.parse().ok())
                    .collect();
                // T(x0, y0) * (visual(Makie.Text, 0, 0; text = "Callout") + visual(Arrows2D, 0, 0, x1 - x0, y1 - y0)),
                // where `Arrows2D` holds a number too
                assert!(code.contains("text = \"Callout\""));
                assert!((nums[0] - start_data[0]).abs() < 1e-3);
                assert!((nums[1] - start_data[1]).abs() < 1e-3);
                assert!((nums[7] - (end_data[0] - start_data[0])).abs() < 1e-3);
                assert!((nums[8] - (end_data[1] - start_data[1])).abs() < 1e-3);
            }
            other => panic!("expected callout AddMark command, got {other:?}"),
        }

        // 5. Brush selection picks points (2,2) and (3,4) in data [1..5] x [1..5]
        let ax = &g.axes[&10];
        let vp = g.scenes[&1].state.viewport;
        let b0 = data_to_pixel(ax, vp, [1.0, 1.0]).unwrap();
        let b1 = data_to_pixel(ax, vp, [5.0, 5.0]).unwrap();
        ctrl.on_pointer_down(&g, Some(&doc), ToolMode::Brush, [b0[0] as f64, b0[1] as f64], 0);
        let bm = ctrl.on_pointer_move(&g, Some(&doc), [b1[0] as f64, b1[1] as f64]);
        let summary = bm.brush.expect("brush summary");
        assert_eq!(summary.total_points, 2);
        assert_eq!(summary.highlighted_data.len(), 2);
        assert!((summary.x_mean - 2.5).abs() < 1e-6);
        assert!((summary.y_mean - 3.0).abs() < 1e-6);
        let bup = ctrl.on_pointer_up(&g, Some(&doc), [b1[0] as f64, b1[1] as f64]);
        assert!(matches!(
            bup.messages.first(),
            Some(ClientMessage::BrushSelectionChanged {
                axis_id: 10,
                rect: Some(_),
                ..
            })
        ));
        assert!(ctrl.preview_rect_px.is_none());

        // 6. Hit-test text mark place and text body
        let mark_px = data_to_pixel(ax, vp, [5.0, 5.0]).unwrap();
        let hit_place = ctrl.hit_text_mark(&g, Some(&doc), [mark_px[0] as f64, mark_px[1] as f64]);
        assert_eq!(hit_place, Some((1, "Hello".to_string(), mark_px)));
        let hit_body = ctrl.hit_text_mark(&g, Some(&doc), [mark_px[0] as f64 + 18.0, mark_px[1] as f64]);
        assert_eq!(hit_body, Some((1, "Hello".to_string(), mark_px)));
    }
}
