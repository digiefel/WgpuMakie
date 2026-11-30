//! Direct manipulation controller for mark handles, layout resizing, guide dragging, insets, and brushing.

use crate::camera::{apply_scale, inverse_scale, point_to_value};
use crate::scene::SceneGraph;
use wgpu_makie_proto::{
    AxisMeta, ClientMessage, EditorCommand, EditorDocumentSnapshot, EditorMarkSpec,
    LayoutBlockKind, LayoutMeta, PrimitiveKind,
};

const HANDLE_HIT_PX: f64 = 10.0;
const SPLIT_HIT_PX: f64 = 7.0;
const MIN_DRAG_PX: f64 = 4.0;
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
        /// The code of a label, `T(x, y) * TextMark(...)`: dropped near a corner of the panel it
        /// snaps there in `rel` units, and elsewhere it takes values on the axes.
        label_code: Option<String>,
        start_px: [f64; 2],
    },
    InsetResize {
        inset_id: u32,
        corner: u8,
        parent_bbox: [f32; 4],
        orig_bbox_rel: [f64; 4],
        start_px: [f64; 2],
    },
    BlockMove {
        block_id: u64,
        kind: LayoutBlockKind,
        inset_id: Option<u32>,
        parent_bbox: Option<[f32; 4]>,
        orig_bbox: [f32; 4],
        orig_dock: String,
        orig_halign: f32,
        orig_valign: f32,
        start_px: [f64; 2],
    },
    LayoutSplit {
        is_vertical: bool,
        index: u32,
        span_min: f32,
        span_max: f32,
        orig_share: f32,
        orig_pos: f32,
        samples: Vec<wgpu_makie_proto::SplitSample>,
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

#[derive(Debug, Default)]
pub struct DirectManipController {
    pub active_drag: Option<DragTarget>,
    pub preview_rect_px: Option<[f32; 4]>,
    pub preview_line_px: Option<([f32; 2], [f32; 2])>,
    pub preview_split_px: Option<(bool, f32, f32, f32)>,
    /// Boxes of the grid's blocks while a split is dragged, as `(block_id, bbox_px)`.
    pub preview_split_blocks: Vec<(u64, [f32; 4])>,
    /// The corner where a dragged label will snap, in pixels.
    pub preview_snap_px: Option<[f32; 2]>,
    pub preview_block_px: Option<[f32; 4]>,
    pub preview_dock_zone: Option<String>,
    pub preview_drag: Option<crate::dragology::DragPreview>,
    pub last_brush: Option<BrushSummary>,
}

impl DirectManipController {
    pub fn cancel_drag(&mut self) {
        self.active_drag = None;
        self.preview_rect_px = None;
        self.preview_line_px = None;
        self.preview_split_px = None;
        self.preview_split_blocks.clear();
        self.preview_snap_px = None;
        self.preview_block_px = None;
        self.preview_dock_zone = None;
        self.preview_drag = None;
        self.preview_drag = None;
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

    /// Hit-test the place or the label box of a mark with a `TextMark("…")`, in bottom-left unitless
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

        if tool == ToolMode::Edit {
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
                                && m.code.contains("TextMark(")
                                && !m.code.contains("ArrowMark(")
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

            // 2. Inset corner resize & block move (Inset / Legend / Colorbar).
            if let Some(layout) = &graph.layout {
                if let Some((ins_idx, blk, corner)) = hit_inset_corner(layout, pos_px) {
                    if let Some(doc) = doc_opt {
                        if let Some(ins_spec) = doc.insets.get(ins_idx) {
                            let parent_bbox = find_parent_axis_bbox(layout, blk);
                            self.active_drag = Some(DragTarget::InsetResize {
                                inset_id: ins_spec.id,
                                corner,
                                parent_bbox,
                                orig_bbox_rel: ins_spec.bbox,
                                start_px: pos_px,
                            });
                            return out;
                        }
                    }
                }

                // Prefer Inset over Legend over Colorbar when overlapping.
                let mut inset_counter = 0usize;
                for blk in &layout.blocks {
                    if blk.kind == LayoutBlockKind::Inset {
                        let cur_ins_id = doc_opt
                            .and_then(|d| d.insets.get(inset_counter))
                            .map(|i| i.id);
                        inset_counter += 1;
                        if inside_bbox(pos_px, blk.bbox_px) {
                            let parent_bbox = Some(find_parent_axis_bbox(layout, blk));
                            self.active_drag = Some(DragTarget::BlockMove {
                                block_id: blk.block_id,
                                kind: blk.kind,
                                inset_id: cur_ins_id,
                                parent_bbox,
                                orig_bbox: blk.bbox_px,
                                orig_dock: blk.dock_position.clone(),
                                orig_halign: blk.halign,
                                orig_valign: blk.valign,
                                start_px: pos_px,
                            });
                            self.preview_block_px = Some(blk.bbox_px);
                            return out;
                        }
                    }
                }

                for blk in &layout.blocks {
                    if matches!(blk.kind, LayoutBlockKind::Legend | LayoutBlockKind::Colorbar)
                        && inside_bbox(pos_px, blk.bbox_px)
                    {
                        self.active_drag = Some(DragTarget::BlockMove {
                            block_id: blk.block_id,
                            kind: blk.kind,
                            inset_id: None,
                            parent_bbox: None,
                            orig_bbox: blk.bbox_px,
                            orig_dock: blk.dock_position.clone(),
                            orig_halign: blk.halign,
                            orig_valign: blk.valign,
                            start_px: pos_px,
                        });
                        self.preview_block_px = Some(blk.bbox_px);
                        return out;
                    }
                }

                // 3. Subplot divider splits.
                for sp in &layout.splits {
                    if sp.is_vertical {
                        if (pos_px[0] - sp.pos_px as f64).abs() <= SPLIT_HIT_PX
                            && pos_px[1] >= sp.span_min_px as f64
                            && pos_px[1] <= sp.span_max_px as f64
                        {
                            self.active_drag = Some(DragTarget::LayoutSplit {
                                is_vertical: true,
                                index: sp.index,
                                span_min: sp.span_min_px,
                                span_max: sp.span_max_px,
                                orig_share: sp.share,
                                orig_pos: sp.pos_px,
                                samples: sp.samples.clone(),
                                start_px: pos_px,
                            });
                            self.preview_split_px = Some((true, sp.pos_px, sp.span_min_px, sp.span_max_px));
                            return out;
                        }
                    } else if (pos_px[1] - sp.pos_px as f64).abs() <= SPLIT_HIT_PX
                        && pos_px[0] >= sp.span_min_px as f64
                        && pos_px[0] <= sp.span_max_px as f64
                    {
                        self.active_drag = Some(DragTarget::LayoutSplit {
                            is_vertical: false,
                            index: sp.index,
                            span_min: sp.span_min_px,
                            span_max: sp.span_max_px,
                            orig_share: sp.share,
                            orig_pos: sp.pos_px,
                            samples: sp.samples.clone(),
                            start_px: pos_px,
                        });
                        self.preview_split_px = Some((false, sp.pos_px, sp.span_min_px, sp.span_max_px));
                        return out;
                    }
                }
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
            DragTarget::InsetResize {
                corner,
                parent_bbox,
                orig_bbox_rel,
                start_px,
                ..
            } => {
                let next_rel = updated_inset_bbox(*parent_bbox, *orig_bbox_rel, *corner, *start_px, pos_px);
                self.preview_block_px = Some([
                    parent_bbox[0] + next_rel[0] as f32 * parent_bbox[2],
                    parent_bbox[1] + next_rel[2] as f32 * parent_bbox[3],
                    ((next_rel[1] - next_rel[0]) as f32) * parent_bbox[2],
                    ((next_rel[3] - next_rel[2]) as f32) * parent_bbox[3],
                ]);
            }
            DragTarget::BlockMove {
                block_id,
                kind,
                orig_bbox,
                start_px,
                ..
            } => {
                let dx = (pos_px[0] - start_px[0]) as f32;
                let dy = (pos_px[1] - start_px[1]) as f32;
                let dragged = [
                    orig_bbox[0] + dx,
                    orig_bbox[1] + dy,
                    orig_bbox[2],
                    orig_bbox[3],
                ];
                if let Some(spec) = graph
                    .layout
                    .as_ref()
                    .and_then(|l| l.drag_specs.iter().find(|s| s.block_id == *block_id))
                {
                    let dp = crate::dragology::evaluate_drag_spec(spec, dragged);
                    self.preview_block_px = Some(dp.target_bbox_px);
                    self.preview_dock_zone = Some(dp.state.dock_position.clone());
                    self.preview_drag = Some(dp);
                } else if *kind == LayoutBlockKind::Legend {
                    self.preview_drag = None;
                    if let Some(layout) = &graph.layout {
                        let (zone, _, _, snapped_box) = classify_block_dock_zone(layout, dragged);
                        self.preview_block_px = Some(snapped_box);
                        self.preview_dock_zone = Some(zone);
                    } else {
                        self.preview_block_px = Some(dragged);
                    }
                } else if *kind == LayoutBlockKind::Colorbar {
                    self.preview_drag = None;
                    self.preview_block_px = Some(dragged);
                    if let Some(layout) = &graph.layout {
                        let (mut zone, _, _, _) = classify_block_dock_zone(layout, dragged);
                        if zone == "inside" {
                            zone = nearest_outer_dock(layout, dragged);
                        }
                        self.preview_dock_zone = Some(zone);
                    }
                } else {
                    self.preview_drag = None;
                    self.preview_block_px = Some(dragged);
                    self.preview_dock_zone = None;
                }
            }
            DragTarget::LayoutSplit {
                is_vertical,
                span_min,
                span_max,
                orig_pos,
                samples,
                start_px,
                ..
            } => {
                let delta = if *is_vertical {
                    (pos_px[0] - start_px[0]) as f32
                } else {
                    (pos_px[1] - start_px[1]) as f32
                };
                let pos = *orig_pos + delta;
                match crate::dragology::evaluate_split(samples, pos) {
                    Some(p) => {
                        self.preview_split_px = Some((*is_vertical, p.pos_px, *span_min, *span_max));
                        self.preview_split_blocks = p.layout_blocks;
                    }
                    None => self.preview_split_px = Some((*is_vertical, pos, *span_min, *span_max)),
                }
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
        _doc_opt: Option<&EditorDocumentSnapshot>,
        pos_px: [f64; 2],
    ) -> ManipOutcome {
        let mut out = ManipOutcome::default();
        let Some(drag) = self.active_drag.take() else {
            return out;
        };
        self.preview_line_px = None;
        self.preview_split_px = None;
        self.preview_split_blocks.clear();
        self.preview_snap_px = None;
        self.preview_block_px = None;
        self.preview_dock_zone = None;
        self.preview_drag = None;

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
            DragTarget::InsetResize {
                inset_id,
                corner,
                parent_bbox,
                orig_bbox_rel,
                start_px,
            } => {
                self.preview_rect_px = None;
                let next_rel = updated_inset_bbox(parent_bbox, orig_bbox_rel, corner, start_px, pos_px);
                let fwd = EditorCommand::MoveInset {
                    id: inset_id,
                    bbox: next_rel,
                };
                let inv = EditorCommand::MoveInset {
                    id: inset_id,
                    bbox: orig_bbox_rel,
                };
                out.undo_pair = Some((fwd.clone(), inv));
                out.messages.push(ClientMessage::EditorCommand { command: fwd });
            }
            DragTarget::BlockMove {
                block_id,
                kind,
                inset_id,
                parent_bbox,
                orig_bbox,
                orig_dock,
                orig_halign,
                orig_valign,
                start_px,
            } => {
                self.preview_rect_px = None;
                let dx = (pos_px[0] - start_px[0]) as f32;
                let dy = (pos_px[1] - start_px[1]) as f32;
                if dx.abs() < 2.0 && dy.abs() < 2.0 {
                    return out;
                }
                if kind == LayoutBlockKind::Inset {
                    if let (Some(iid), Some(pb)) = (inset_id, parent_bbox) {
                        let w = (orig_bbox[2] / pb[2].max(1.0)) as f64;
                        let h = (orig_bbox[3] / pb[3].max(1.0)) as f64;
                        let x0 = (((orig_bbox[0] + dx - pb[0]) / pb[2].max(1.0)) as f64)
                            .clamp(0.02, 0.98 - w);
                        let y0 = (((orig_bbox[1] + dy - pb[1]) / pb[3].max(1.0)) as f64)
                            .clamp(0.02, 0.98 - h);
                        let orig_x0 = ((orig_bbox[0] - pb[0]) / pb[2].max(1.0)) as f64;
                        let orig_y0 = ((orig_bbox[1] - pb[1]) / pb[3].max(1.0)) as f64;
                        let fwd = EditorCommand::MoveInset {
                            id: iid,
                            bbox: [x0, x0 + w, y0, y0 + h],
                        };
                        let inv = EditorCommand::MoveInset {
                            id: iid,
                            bbox: [orig_x0, orig_x0 + w, orig_y0, orig_y0 + h],
                        };
                        out.undo_pair = Some((fwd.clone(), inv));
                        out.messages.push(ClientMessage::EditorCommand { command: fwd });
                    }
                } else if let Some(layout) = &graph.layout {
                    let dragged = [
                        orig_bbox[0] + dx,
                        orig_bbox[1] + dy,
                        orig_bbox[2],
                        orig_bbox[3],
                    ];
                    let (mut zone, halign, valign) = if let Some(spec) =
                        layout.drag_specs.iter().find(|s| s.block_id == block_id)
                    {
                        let dp = crate::dragology::evaluate_drag_spec(spec, dragged);
                        (dp.state.dock_position, dp.state.halign, dp.state.valign)
                    } else {
                        let (mut z, ha, va, _) = classify_block_dock_zone(layout, dragged);
                        if kind == LayoutBlockKind::Colorbar && z == "inside" {
                            z = nearest_outer_dock(layout, dragged);
                        }
                        (z, ha, va)
                    };
                    if kind == LayoutBlockKind::Colorbar && zone == "inside" {
                        zone = nearest_outer_dock(layout, dragged);
                    }
                    let fwd = EditorCommand::MoveBlock {
                        block_id,
                        kind,
                        dock_position: zone,
                        halign,
                        valign,
                    };
                    let inv = EditorCommand::MoveBlock {
                        block_id,
                        kind,
                        dock_position: orig_dock,
                        halign: orig_halign,
                        valign: orig_valign,
                    };
                    out.undo_pair = Some((fwd.clone(), inv));
                    out.messages.push(ClientMessage::EditorCommand { command: fwd });
                }
            }
            DragTarget::LayoutSplit {
                is_vertical,
                index,
                orig_share,
                orig_pos,
                samples,
                start_px,
                ..
            } => {
                self.preview_rect_px = None;
                let delta = if is_vertical {
                    (pos_px[0] - start_px[0]) as f32
                } else {
                    (pos_px[1] - start_px[1]) as f32
                };
                if delta.abs() < 2.0 {
                    return out;
                }
                let Some(p) = crate::dragology::evaluate_split(&samples, orig_pos + delta) else {
                    return out;
                };
                let fwd = EditorCommand::ResizeLayoutSplit { is_vertical, index, share: p.share };
                let inv = EditorCommand::ResizeLayoutSplit { is_vertical, index, share: orig_share };
                out.undo_pair = Some((fwd.clone(), inv));
                out.messages.push(ClientMessage::EditorCommand { command: fwd });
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
                if let Some(cmd) =
                    build_create_command(graph, mode, ax, vp, start_px, pos_px)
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

/// Classify a dragged block rectangle into an outer dock (`left`/`right`/`top`/`bottom`) or
/// an `inside` alignment `(halign, valign)` with its resolved canvas rectangle.
pub fn classify_block_dock_zone(
    layout: &LayoutMeta,
    dragged_bbox: [f32; 4],
) -> (String, f32, f32, [f32; 4]) {
    let lw = (dragged_bbox[2] as f64).max(0.0);
    let lh = (dragged_bbox[3] as f64).max(0.0);
    let cx = dragged_bbox[0] as f64 + 0.5 * lw;
    let cy = dragged_bbox[1] as f64 + 0.5 * lh;

    if let Some(ax_blk) = layout
        .blocks
        .iter()
        .find(|b| matches!(b.kind, LayoutBlockKind::Axis | LayoutBlockKind::Axis3))
    {
        let ax_x0 = ax_blk.bbox_px[0] as f64;
        let ax_y0 = ax_blk.bbox_px[1] as f64;
        let ax_w = (ax_blk.bbox_px[2] as f64).max(1.0);
        let ax_h = (ax_blk.bbox_px[3] as f64).max(1.0);
        let ax_x1 = ax_x0 + ax_w;
        let ax_y1 = ax_y0 + ax_h;

        if cx >= ax_x0 && cx <= ax_x1 && cy >= ax_y0 && cy <= ax_y1 {
            let span_x = (ax_w - lw).max(1.0);
            let span_y = (ax_h - lh).max(1.0);
            let mut hx = ((dragged_bbox[0] as f64 - ax_x0) / span_x).clamp(0.0, 1.0) as f32;
            let mut hy = ((dragged_bbox[1] as f64 - ax_y0) / span_y).clamp(0.0, 1.0) as f32;

            // Snap to frame edges when dragged within 12 px so corners are effortless to hit.
            const EDGE_SNAP_PX: f64 = 12.0;
            if dragged_bbox[0] as f64 - ax_x0 <= EDGE_SNAP_PX {
                hx = 0.0;
            } else if ax_x1 - (dragged_bbox[0] as f64 + lw) <= EDGE_SNAP_PX {
                hx = 1.0;
            }
            if dragged_bbox[1] as f64 - ax_y0 <= EDGE_SNAP_PX {
                hy = 0.0;
            } else if ax_y1 - (dragged_bbox[1] as f64 + lh) <= EDGE_SNAP_PX {
                hy = 1.0;
            }

            let snap_x = ax_x0 as f32 + hx * (ax_w - lw).max(0.0) as f32;
            let snap_y = ax_y0 as f32 + hy * (ax_h - lh).max(0.0) as f32;
            return (
                "inside".into(),
                hx,
                hy,
                [snap_x, snap_y, dragged_bbox[2], dragged_bbox[3]],
            );
        }

        let dx_left = (ax_x0 - cx).max(0.0);
        let dx_right = (cx - ax_x1).max(0.0);
        let dy_bot = (ax_y0 - cy).max(0.0);
        let dy_top = (cy - ax_y1).max(0.0);
        let max_d = dx_left.max(dx_right).max(dy_bot).max(dy_top);
        let hx = ((cx - ax_x0) / ax_w).clamp(0.0, 1.0) as f32;
        let hy = ((cy - ax_y0) / ax_h).clamp(0.0, 1.0) as f32;
        let zone = if max_d == dx_left {
            ("left".into(), 0.0, hy)
        } else if max_d == dx_right {
            ("right".into(), 1.0, hy)
        } else if max_d == dy_bot {
            ("bottom".into(), hx, 0.0)
        } else {
            ("top".into(), hx, 1.0)
        };
        return (zone.0, zone.1, zone.2, dragged_bbox);
    }

    let w = (layout.figure_size[0] as f64 - lw).max(1.0);
    let h = (layout.figure_size[1] as f64 - lh).max(1.0);
    let fx = (dragged_bbox[0] as f64 / w).clamp(0.0, 1.0) as f32;
    let fy = (dragged_bbox[1] as f64 / h).clamp(0.0, 1.0) as f32;
    ("inside".into(), fx, fy, dragged_bbox)
}

fn nearest_outer_dock(layout: &LayoutMeta, dragged_bbox: [f32; 4]) -> String {
    let cx = dragged_bbox[0] as f64 + 0.5 * (dragged_bbox[2] as f64).max(0.0);
    let cy = dragged_bbox[1] as f64 + 0.5 * (dragged_bbox[3] as f64).max(0.0);
    if let Some(ax_blk) = layout
        .blocks
        .iter()
        .find(|b| matches!(b.kind, LayoutBlockKind::Axis | LayoutBlockKind::Axis3))
    {
        let ax_x0 = ax_blk.bbox_px[0] as f64;
        let ax_y0 = ax_blk.bbox_px[1] as f64;
        let ax_x1 = ax_x0 + (ax_blk.bbox_px[2] as f64).max(1.0);
        let ax_y1 = ax_y0 + (ax_blk.bbox_px[3] as f64).max(1.0);
        let d_left = (cx - ax_x0).abs();
        let d_right = (ax_x1 - cx).abs();
        let d_bot = (cy - ax_y0).abs();
        let d_top = (ax_y1 - cy).abs();
        let m = d_left.min(d_right).min(d_bot).min(d_top);
        if m == d_left {
            return "left".into();
        } else if m == d_bot {
            return "bottom".into();
        } else if m == d_top {
            return "top".into();
        }
    }
    "right".into()
}

/// Classify a pointer drop position into dock edge (`left`/`right`/`top`/`bottom`) or floating `inside` (`halign`, `valign`).
pub fn classify_dock_zone(layout: &LayoutMeta, pos_px: [f64; 2]) -> (String, f32, f32) {
    let (zone, hx, hy, _) =
        classify_block_dock_zone(layout, [pos_px[0] as f32, pos_px[1] as f32, 0.0, 0.0]);
    (zone, hx, hy)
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

/// Find the string literal of the first `TextMark("…")` in the mark code `code`.
/// Return its byte range, quotes included, and its text with `\"`, `\\` and `\$` unescaped.
pub fn text_mark_literal(code: &str) -> Option<(std::ops::Range<usize>, String)> {
    let open = code.find("TextMark(\"")? + "TextMark(".len();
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

/// Replace the text of the first `TextMark("…")` in the mark code `code` with `text`.
pub fn replace_text_mark_literal(code: &str, text: &str) -> Option<String> {
    let (range, _) = text_mark_literal(code)?;
    let escaped = text.replace('\\', "\\\\").replace('"', "\\\"").replace('$', "\\$");
    Some(format!("{}\"{}\"{}", &code[..range.start], escaped, &code[range.end..]))
}

fn find_parent_axis_bbox(layout: &LayoutMeta, blk: &wgpu_makie_proto::LayoutBlockMeta) -> [f32; 4] {
    if let Some(pid) = blk.parent_axis_id {
        if let Some(ax_b) = layout.blocks.iter().find(|b| b.block_id == pid) {
            return ax_b.bbox_px;
        }
    }
    layout
        .blocks
        .iter()
        .find(|b| b.kind == LayoutBlockKind::Axis && b.row_span == blk.row_span && b.col_span == blk.col_span)
        .map(|b| b.bbox_px)
        .unwrap_or([0.0, 0.0, layout.figure_size[0].max(1.0), layout.figure_size[1].max(1.0)])
}

fn hit_inset_corner<'a>(
    layout: &'a LayoutMeta,
    pos_px: [f64; 2],
) -> Option<(usize, &'a wgpu_makie_proto::LayoutBlockMeta, u8)> {
    let mut idx = 0usize;
    for blk in &layout.blocks {
        if blk.kind != LayoutBlockKind::Inset {
            continue;
        }
        let [x, y, w, h] = blk.bbox_px;
        let corners = [
            (0u8, [x, y]),
            (1u8, [x + w, y]),
            (2u8, [x + w, y + h]),
            (3u8, [x, y + h]),
        ];
        for (c, cp) in corners {
            let dx = pos_px[0] - cp[0] as f64;
            let dy = pos_px[1] - cp[1] as f64;
            if dx * dx + dy * dy <= HANDLE_HIT_PX * HANDLE_HIT_PX {
                return Some((idx, blk, c));
            }
        }
        idx += 1;
    }
    None
}

fn updated_inset_bbox(
    parent_bbox: [f32; 4],
    orig: [f64; 4],
    corner: u8,
    start_px: [f64; 2],
    pos_px: [f64; 2],
) -> [f64; 4] {
    let dfx = (pos_px[0] - start_px[0]) / (parent_bbox[2] as f64).max(1.0);
    let dfy = (pos_px[1] - start_px[1]) / (parent_bbox[3] as f64).max(1.0);
    let [mut x0, mut x1, mut y0, mut y1] = orig;
    match corner {
        0 => {
            x0 = (x0 + dfx).clamp(0.02, x1 - 0.10);
            y0 = (y0 + dfy).clamp(0.02, y1 - 0.10);
        }
        1 => {
            x1 = (x1 + dfx).clamp(x0 + 0.10, 0.98);
            y0 = (y0 + dfy).clamp(0.02, y1 - 0.10);
        }
        2 => {
            x1 = (x1 + dfx).clamp(x0 + 0.10, 0.98);
            y1 = (y1 + dfy).clamp(y0 + 0.10, 0.98);
        }
        3 => {
            x0 = (x0 + dfx).clamp(0.02, x1 - 0.10);
            y1 = (y1 + dfy).clamp(y0 + 0.10, 0.98);
        }
        _ => {}
    }
    [x0, x1, y0, y1]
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

fn build_create_command(
    graph: &SceneGraph,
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

    let f = fmt_f64;
    let mark = |code: String| Some(EditorCommand::AddMark { code });

    match mode {
        ToolMode::AddText => mark(format!("T({}, {}) * TextMark(\"Note\")", f(d1[0]), f(d1[1]))),
        ToolMode::AddHLine => mark(format!("HLineMark({})", f(d1[1]))),
        ToolMode::AddVLine => mark(format!("VLineMark({})", f(d1[0]))),
        ToolMode::AddArrow if has_drag => mark(format!(
            "ArrowMark(({}, {}), ({}, {}))",
            f(d0[0]),
            f(d0[1]),
            f(d1[0]),
            f(d1[1])
        )),
        // The text sits at the drag start and the arrow points to the release.
        ToolMode::AddCallout if has_drag => mark(format!(
            "T({}, {}) * (TextMark(\"Callout\") + ArrowMark((0, 0), ({}, {})))",
            f(d0[0]),
            f(d0[1]),
            f(d1[0] - d0[0]),
            f(d1[1] - d0[1])
        )),
        ToolMode::AddVSpan if has_drag => mark(format!(
            "VSpanMark({}, {})",
            f(d0[0].min(d1[0])),
            f(d0[0].max(d1[0]))
        )),
        ToolMode::AddHSpan if has_drag => mark(format!(
            "HSpanMark({}, {})",
            f(d0[1].min(d1[1])),
            f(d0[1].max(d1[1]))
        )),
        // TODO: resize handles for RectMark
        ToolMode::AddRect if has_drag => mark(format!(
            "T({}, {}) * RectMark(w = {}, h = {}, color = (:gray50, 0.2))",
            f(0.5 * (d0[0] + d1[0])),
            f(0.5 * (d0[1] + d1[1])),
            f((d1[0] - d0[0]).abs()),
            f((d1[1] - d0[1]).abs())
        )),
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
        LayoutBlockMeta, LayoutSplitMeta, LightState, PlotPayload, ScatterData, ScalarOrBuffer,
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
            interactions: Default::default(),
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
                nrows: 1,
                ncols: 2,
                figure_size: [900.0, 400.0],
                blocks: vec![
                    LayoutBlockMeta {
                        block_id: 10,
                        kind: LayoutBlockKind::Axis,
                        bbox_px: [50.0, 50.0, 400.0, 300.0],
                        parent_axis_id: None,
                        scene_id: Some(1),
                        row_span: [1, 1],
                        col_span: [1, 1],
                        halign: 0.5,
                        valign: 0.5,
                        rel_size: [1.0, 1.0],
                        dock_position: "left".into(),
                    },
                    LayoutBlockMeta {
                        block_id: 99,
                        kind: LayoutBlockKind::Legend,
                        bbox_px: [780.0, 160.0, 100.0, 80.0],
                        parent_axis_id: None,
                        scene_id: None,
                        row_span: [1, 1],
                        col_span: [2, 2],
                        halign: 0.95,
                        valign: 0.95,
                        rel_size: [0.2, 0.2],
                        dock_position: "right".into(),
                    },
                    LayoutBlockMeta {
                        block_id: 11,
                        kind: LayoutBlockKind::Inset,
                        bbox_px: [274.0, 218.0, 156.0, 117.0],
                        parent_axis_id: Some(10),
                        scene_id: None,
                        row_span: [1, 1],
                        col_span: [1, 1],
                        halign: 0.9,
                        valign: 0.9,
                        rel_size: [0.39, 0.39],
                        dock_position: "inside".into(),
                    },
                ],
                splits: vec![LayoutSplitMeta {
                    is_vertical: true,
                    index: 1,
                    pos_px: 455.0,
                    span_min_px: 50.0,
                    span_max_px: 350.0,
                    share: 0.5,
                    samples: vec![
                        wgpu_makie_proto::SplitSample { share: 0.1, pos_px: 155.0, layout_blocks: vec![] },
                        wgpu_makie_proto::SplitSample { share: 0.9, pos_px: 755.0, layout_blocks: vec![] },
                    ],
                }],
                drag_specs: vec![],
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
                code: "T(5, 5) * TextMark(\"Hello\")".into(),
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

        // 2. Legend drag onto canvas -> dock_position = "inside"
        ctrl.on_pointer_down(&g, Some(&doc), ToolMode::Edit, [820.0, 200.0], 0);
        ctrl.on_pointer_move(&g, Some(&doc), [150.0, 280.0]);
        let leg_up = ctrl.on_pointer_up(&g, Some(&doc), [150.0, 280.0]);
        assert!(matches!(
            leg_up.messages.first(),
            Some(ClientMessage::EditorCommand {
                command: EditorCommand::MoveBlock {
                    kind: LayoutBlockKind::Legend,
                    dock_position,
                    ..
                }
            }) if dock_position == "inside"
        ));
        let layout_ref = g.layout.as_ref().unwrap();
        assert_eq!(classify_dock_zone(layout_ref, [430.0, 330.0]).0, "inside");
        assert_eq!(classify_dock_zone(layout_ref, [470.0, 200.0]).0, "right");
        assert_eq!(classify_dock_zone(layout_ref, [250.0, 370.0]).0, "top");

        // 3. Split drag
        ctrl.on_pointer_down(&g, Some(&doc), ToolMode::Edit, [455.0, 200.0], 0);
        ctrl.on_pointer_move(&g, Some(&doc), [500.0, 200.0]);
        let sp_up = ctrl.on_pointer_up(&g, Some(&doc), [500.0, 200.0]);
        assert!(matches!(
            sp_up.messages.first(),
            Some(ClientMessage::EditorCommand {
                command: EditorCommand::ResizeLayoutSplit {
                    is_vertical: true,
                    index: 1,
                    ..
                }
            })
        ));

        // 4. Create arrow
        ctrl.on_pointer_down(&g, Some(&doc), ToolMode::AddArrow, [100.0, 100.0], 0);
        ctrl.on_pointer_move(&g, Some(&doc), [250.0, 200.0]);
        assert!(ctrl.is_creating_arrow_like());
        let ar_up = ctrl.on_pointer_up(&g, Some(&doc), [250.0, 200.0]);
        assert!(!ctrl.is_creating_arrow_like());
        assert!(matches!(
            ar_up.messages.first(),
            Some(ClientMessage::EditorCommand {
                command: EditorCommand::AddMark { code }
            }) if code.starts_with("ArrowMark(")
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
                command: EditorCommand::AddMark { code },
            }) => {
                let nums: Vec<f64> = code
                    .split(|c: char| !(c.is_ascii_digit() || c == '.' || c == '-'))
                    .filter_map(|t| t.parse().ok())
                    .collect();
                // T(x0, y0) * (TextMark("Callout") + ArrowMark((0, 0), (x1 - x0, y1 - y0)))
                assert!(code.contains("TextMark(\"Callout\")"));
                assert!((nums[0] - start_data[0]).abs() < 1e-3);
                assert!((nums[1] - start_data[1]).abs() < 1e-3);
                assert!((nums[4] - (end_data[0] - start_data[0])).abs() < 1e-3);
                assert!((nums[5] - (end_data[1] - start_data[1])).abs() < 1e-3);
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

    #[test]
    fn legend_corner_drag_snaps_to_corners_and_centers_outside() {
        let (g, doc) = test_scene_graph();
        let layout_ref = g.layout.as_ref().unwrap();
        let mut ctrl = DirectManipController::default();

        // Axis box is [50, 50, 400, 300] (x in 50..450, y in 50..350); legend size is 100x80 at [780, 160].
        // Dragging near top-right corner while grabbing the left half of the legend:
        // start at [800, 180], move to [368, 286] => dragged bbox [348, 266, 100, 80], center [398, 306] (inside),
        // within 12 px of right (450) and top (350) => snaps to ("inside", 1.0, 1.0) and [350, 270, 100, 80].
        ctrl.on_pointer_down(&g, Some(&doc), ToolMode::Edit, [800.0, 180.0], 0);
        ctrl.on_pointer_move(&g, Some(&doc), [368.0, 286.0]);
        assert_eq!(ctrl.preview_dock_zone.as_deref(), Some("inside"));
        assert_eq!(ctrl.preview_block_px, Some([350.0, 270.0, 100.0, 80.0]));
        let up_rt = ctrl.on_pointer_up(&g, Some(&doc), [368.0, 286.0]);
        assert!(ctrl.preview_block_px.is_none());
        assert!(ctrl.preview_dock_zone.is_none());
        assert!(matches!(
            up_rt.messages.first(),
            Some(ClientMessage::EditorCommand {
                command: EditorCommand::MoveBlock {
                    kind: LayoutBlockKind::Legend,
                    dock_position,
                    halign,
                    valign,
                    ..
                }
            }) if dock_position == "inside" && (*halign - 1.0).abs() < 1e-5 && (*valign - 1.0).abs() < 1e-5
        ));

        // Dragging near bottom-left corner => snaps to ("inside", 0.0, 0.0).
        let (zone_lb, hx_lb, hy_lb, box_lb) =
            classify_block_dock_zone(layout_ref, [55.0, 55.0, 100.0, 80.0]);
        assert_eq!(zone_lb, "inside");
        assert!((hx_lb - 0.0).abs() < 1e-5 && (hy_lb - 0.0).abs() < 1e-5);
        assert_eq!(box_lb, [50.0, 50.0, 100.0, 80.0]);

        // Midway inside => smooth un-snapped fractional alignment: x0 = 200 out of travel 300 => halign = 0.5.
        let (zone_mid, hx_mid, hy_mid, _) =
            classify_block_dock_zone(layout_ref, [200.0, 160.0, 100.0, 80.0]);
        assert_eq!(zone_mid, "inside");
        assert!((hx_mid - 0.5).abs() < 1e-5);
        assert!((hy_mid - 0.5).abs() < 1e-5);

        // Dragging box center outside right spine [410, 160, 100, 80] (center x=460 > 450) => "right".
        let (zone_right, _, _, _) = classify_block_dock_zone(layout_ref, [410.0, 160.0, 100.0, 80.0]);
        assert_eq!(zone_right, "right");

        // Dragging box center outside top spine [200, 320, 100, 80] (center y=360 > 350) => "top".
        let (zone_top, _, _, _) = classify_block_dock_zone(layout_ref, [200.0, 320.0, 100.0, 80.0]);
        assert_eq!(zone_top, "top");
    }
}
