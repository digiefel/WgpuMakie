//! Modular interactive plot & layout editor crate for WgpuMakie.

pub mod icons;
pub mod model;
pub mod panels;
pub mod widgets;

pub use model::{EditorAction, EditorModel, EditorTab, InlineTextEdit};
pub use panels::{
    draw_canvas_overlays, draw_editor_panel, draw_inline_text_editor, draw_inspector_dock,
    draw_toolbar, show_timeline_bar,
};

#[cfg(test)]
mod tests {
    use super::*;
    use wgpu_makie_proto::{
        AxisMeta, AxisScale, CameraState, ClientMessage, ColorSource, CoordSpace, EditorAnnotationSpec,
        EditorCommand, EditorDocumentSnapshot, EditorEntryValue, EditorInsetSpec,
        EditorInspectorSpec, EditorLayerSpec, EditorMappingEntry, InspectorMeta, LightState,
        LinesData, PlotPayload, PrimitiveKind, ScalarOrBuffer, SceneState, ServerMessage,
        TypedBuffer,
    };
    use wgpu_makie_scene::{DirectManipController, SceneGraph, ToolMode};

    fn sample_snapshot() -> EditorDocumentSnapshot {
        EditorDocumentSnapshot {
            revision: 1,
            has_grafico: true,
            available_columns: vec!["x".into(), "y".into(), "series".into()],
            header_data_expr: Some("rows".into()),
            header_mapping: vec![
                EditorMappingEntry {
                    role: "x".into(),
                    value_expr: ":x".into(),
                    label: None,
                    transform_expr: None,
                },
                EditorMappingEntry {
                    role: "y".into(),
                    value_expr: ":y".into(),
                    label: None,
                    transform_expr: None,
                },
            ],
            layers: vec![EditorLayerSpec {
                id: 1,
                name: None,
                visible: true,
                data_expr: None,
                mapping: vec![],
                analysis_expr: None,
                plottype_expr: "Scatter".into(),
                visual_kwargs: vec![
                    (
                        "markersize".into(),
                        EditorEntryValue {
                            expr: "12".into(),
                            is_literal: true,
                        },
                    ),
                    (
                        "color".into(),
                        EditorEntryValue {
                            expr: ":steelblue".into(),
                            is_literal: true,
                        },
                    ),
                ],
                is_statement_only: false,
            }],
            scales: vec![],
            coords: vec![],
            legend: vec![],
            theme: None,
            inspector: Some(EditorInspectorSpec {
                show: true,
                title: Some("Signal".into()),
                fields: vec!["series".into()],
                show_coords: true,
                digits: 4,
                has_callback: false,
            }),
            annotations: vec![EditorAnnotationSpec {
                id: 1,
                kind: "text".into(),
                text: "Marker".into(),
                source_expr: None,
                visible: true,
                axis_id: None,
                kwargs: vec![],
            }],
            insets: vec![EditorInsetSpec {
                id: 1,
                visible: true,
                bbox: [0.56, 0.95, 0.56, 0.95],
                xlimits: Some([1.0, 2.0]),
                ylimits: Some([3.0, 4.0]),
                kwargs: vec![],
            }],
            layout_settings: vec![],
            colorbar: vec![],
            code: "@plot data(rows) * mapping(x = :x, y = :y) begin\n    visual(Scatter; markersize = 12)\nend".into(),
            error: None,
        }
    }

    fn sample_graph() -> SceneGraph {
        let mut graph = SceneGraph::default();
        graph.editor_visible = true;
        graph.apply(ServerMessage::UpsertScene {
            scene: SceneState {
                id: 1,
                parent: None,
                viewport: [0.0, 0.0, 600.0, 400.0],
                background: [1.0, 1.0, 1.0, 1.0],
                clear: true,
                visible: true,
                camera: CameraState {
                    view: [1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0],
                    projection: [1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0],
                    projectionview: [1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0],
                    eyeposition: [0.0, 0.0, 1.0],
                    resolution: [600.0, 400.0],
                    is_3d: false,
                    lookat: [0.0, 0.0, 0.0],
                    upvector: [0.0, 1.0, 0.0],
                    fov: 45.0,
                    near: 0.1,
                    far: 100.0,
                },
                lights: LightState {
                    ambient: [0.3, 0.3, 0.3],
                    dir_color: [0.8, 0.8, 0.8],
                    dir_direction: [1.0, 1.0, 1.0],
                    camera_relative: false,
                    dir_lights: vec![],
                    point_lights: vec![],
                },
            },
        });
        graph.apply(ServerMessage::UpsertAxisMeta {
            axis: AxisMeta {
                axis_id: 10,
                data_scene_id: 1,
                block_scene_id: 1,
                limits: [0.0, 0.0, 10.0, 5.0],
                reset_limits: [0.0, 0.0, 10.0, 5.0],
                xscale: AxisScale::Linear,
                yscale: AxisScale::Linear,
                xreversed: false,
                yreversed: false,
                protrusions: [30.0, 10.0, 30.0, 10.0],
                xaxis_top: false,
                yaxis_right: false,
                linked_x: vec![],
                linked_y: vec![],
                makie_tick_plot_ids: vec![],
                custom_xticks: false,
                custom_yticks: false,
                xlabel: "x".into(),
                ylabel: "y".into(),
                title: "Main".into(),
                decorations: Default::default(),
            },
        });
        graph.apply(ServerMessage::UpsertPlot {
            plot: PlotPayload {
                id: 20,
                scene_id: 1,
                z_order: 1,
                visible: true,
                inspectable: true,
                overdraw: false,
                transparency: false,
                depth_shift: 0.0,
                space: CoordSpace::Data,
                markerspace: CoordSpace::Pixel,
                model: [1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0],
                world_normal_matrix: [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0],
                clip_planes: vec![],
                primitive: PrimitiveKind::Lines(LinesData {
                    is_segments: false,
                    positions: TypedBuffer::from_f32(&[1.0, 2.0, 0.0]),
                    colors: ColorSource::Uniform {
                        rgba: [0.2, 0.4, 0.8, 1.0],
                    },
                    linewidth: ScalarOrBuffer::Scalar1(2.0),
                    linecap: 0,
                    joinstyle: 0,
                    miter_limit: 4.0,
                    pattern: None,
                    pattern_length: 1.0,
                    colormap: None,
                }),
                inspector: Some(InspectorMeta {
                    label: "Signal".into(),
                    xlabel: "x".into(),
                    ylabel: "y".into(),
                    zlabel: "z".into(),
                    fields: vec![("series".into(), vec!["alpha".into()])],
                }),
            },
        });
        graph
    }

    #[test]
    fn color_expression_parsing() {
        let steel = widgets::parse_makie_color_expr(":steelblue").unwrap();
        assert!((steel[2] - 0.706).abs() < 1e-3);
        let hex = widgets::parse_makie_color_expr("\"#ff8000\"").unwrap();
        assert!((hex[0] - 1.0).abs() < 1e-3);
        let rgbf = widgets::parse_makie_color_expr("RGBf(0.1, 0.2, 0.3)").unwrap();
        assert!((rgbf[1] - 0.2).abs() < 1e-4);
        assert!(widgets::parse_makie_color_expr("some_fn(x)").is_none());
    }

    #[test]
    fn editor_model_sync_and_undo_redo() {
        let mut model = EditorModel::new();
        assert!(model.apply_server_message(&ServerMessage::SyncEditorState {
            state: sample_snapshot()
        }));
        assert!(model.has_grafico());
        assert_eq!(model.selected_layer, Some(1));

        let mut actions = Vec::new();
        model.push_command(
            &mut actions,
            EditorCommand::SetVisual {
                layer_id: 1,
                key: "markersize".into(),
                expr: "18".into(),
            },
            Some(EditorCommand::SetVisual {
                layer_id: 1,
                key: "markersize".into(),
                expr: "12".into(),
            }),
        );
        assert!(model.can_undo());
        model.undo(&mut actions);
        assert!(model.can_redo());
        model.redo(&mut actions);
        assert_eq!(actions.len(), 3);

        // Add annotation -> server assigns id 7 -> undo removes id 7 -> redo re-adds -> server assigns id 9 -> undo removes id 9
        let mut actions2 = Vec::new();
        model.push_add_annotation(
            &mut actions2,
            EditorCommand::AddAnnotation {
                kind: "text".into(),
                text: "Peak".into(),
                source_expr: None,
                axis_id: Some(10),
                kwargs: vec![("x".into(), "1.0".into()), ("y".into(), "2.0".into())],
            },
        );
        let mut snap7 = sample_snapshot();
        snap7.annotations.push(EditorAnnotationSpec {
            id: 7,
            kind: "text".into(),
            text: "Peak".into(),
            source_expr: None,
            visible: true,
            axis_id: Some(10),
            kwargs: vec![],
        });
        model.apply_server_message(&ServerMessage::SyncEditorState { state: snap7 });
        model.undo(&mut actions2);
        assert!(matches!(
            actions2.last(),
            Some(EditorAction::Send(wgpu_makie_proto::ClientMessage::EditorCommand {
                command: EditorCommand::RemoveAnnotation { id: 7 }
            }))
        ));
        model.redo(&mut actions2);
        let mut snap9 = sample_snapshot();
        snap9.annotations.push(EditorAnnotationSpec {
            id: 9,
            kind: "text".into(),
            text: "Peak".into(),
            source_expr: None,
            visible: true,
            axis_id: Some(10),
            kwargs: vec![],
        });
        model.apply_server_message(&ServerMessage::SyncEditorState { state: snap9 });
        model.undo(&mut actions2);
        assert!(matches!(
            actions2.last(),
            Some(EditorAction::Send(wgpu_makie_proto::ClientMessage::EditorCommand {
                command: EditorCommand::RemoveAnnotation { id: 9 }
            }))
        ));
    }

    #[test]
    fn headless_egui_all_tabs_and_fallback_render() {
        let ctx = egui::Context::default();
        let mut graph = sample_graph();
        let mut model = EditorModel::new();
        model.apply_server_message(&ServerMessage::SyncEditorState {
            state: sample_snapshot(),
        });
        model.set_selection(Some((20, 0)), Some([1.0, 2.0, 0.0]));
        model.show_inspector_dock = true;
        model.hovered_sample = Some((20, 0, [1.0, 2.0, 0.0]));

        for tab in [
            EditorTab::Layers,
            EditorTab::AxesScales,
            EditorTab::Annotations,
            EditorTab::Style,
            EditorTab::Timeline,
            EditorTab::Inspector,
            EditorTab::Code,
        ] {
            model.active_tab = tab;
            model.tool_mode = ToolMode::Edit;
            let manip = DirectManipController::default();
            let mut out = ctx.run_ui(egui::RawInput::default(), |ui| {
                egui::Panel::top("top").show(ui, |ui| {
                    let _ = draw_toolbar(ui, &mut model, &graph, 120.0, 8.3);
                });
                egui::Panel::right("right").show(ui, |ui| {
                    let _ = draw_editor_panel(ui, &mut model, &mut graph);
                });
                let _ = show_timeline_bar(ui, &mut model);
                let rect = ui.available_rect_before_wrap();
                draw_canvas_overlays(ui.ctx(), &graph, &manip, &model, rect);
            });
            out.textures_delta.clear();
        }

        // Timeline playback & bottom bar tests
        model.apply_server_message(&ServerMessage::SyncTimelineState {
            timeline: wgpu_makie_proto::TimelineState {
                has_timeline: true,
                duration: 2.0,
                current_time: 0.5,
                playing: true,
                looping: true,
                speed: 2.0,
                channels: vec![wgpu_makie_proto::TimelineChannelMeta {
                    id: 1,
                    label: "phase".into(),
                    segments: vec![wgpu_makie_proto::TimelineSegmentMeta {
                        start: 0.0,
                        stop: 2.0,
                        label: "0.0..2.0s".into(),
                    }],
                }],
            },
        });
        assert!(model.is_timeline_playing());
        let act = model.step_playback(0.5);
        assert!(act.is_some());
        assert!((model.timeline.as_ref().unwrap().current_time - 1.5).abs() < 1e-6);
        let _ = model.step_playback(0.5); // wraps to 0.5
        assert!((model.timeline.as_ref().unwrap().current_time - 0.5).abs() < 1e-6);
        let mut out_tl = ctx.run_ui(egui::RawInput::default(), |ui| {
            let _ = show_timeline_bar(ui, &mut model);
        });
        out_tl.textures_delta.clear();

        // Plain Makie fallback when no Grafico snapshot is present
        let mut plain_model = EditorModel::new();
        let mut out_plain = ctx.run_ui(egui::RawInput::default(), |ui| {
            egui::Panel::right("right_plain").show(ui, |ui| {
                let _ = draw_editor_panel(ui, &mut plain_model, &mut graph);
            });
        });
        out_plain.textures_delta.clear();

        // Standalone inspector dock renders cleanly on selection
        let mut out_dock = ctx.run_ui(egui::RawInput::default(), |ui| {
            let _ = draw_inspector_dock(ui, &mut model, &graph);
        });
        out_dock.textures_delta.clear();
    }

    #[test]
    fn unfolded_layer_shows_only_what_the_spec_sets() {
        let ctx = egui::Context::default();
        let mut graph = sample_graph();
        let mut model = EditorModel::new();
        model.apply_server_message(&ServerMessage::SyncEditorState { state: sample_snapshot() });
        let mut out = ctx.run_ui(egui::RawInput::default(), |ui| {
            egui::Panel::right("editor").exact_size(268.0).show(ui, |ui| {
                let _ = draw_editor_panel(ui, &mut model, &mut graph);
            });
        });
        out.textures_delta.clear();
        let texts: Vec<String> = out
            .shapes
            .iter()
            .filter_map(|cs| match &cs.shape {
                egui::Shape::Text(t) => Some(t.galley.text().to_string()),
                _ => None,
            })
            .collect();
        let shown = |s: &str| texts.iter().any(|t| t == s);
        // The layer sets markersize and color, and gets x and y from the header.
        assert!(shown("markersize") && shown("color"), "{texts:?}");
        assert!(shown("header"), "inherited header mappings are listed: {texts:?}");
        assert!(!shown("alpha") && !shown("marker"), "no rows for attributes the spec does not set: {texts:?}");
    }

    #[test]
    fn dragging_a_layer_onto_another_moves_it() {
        let mut snap = sample_snapshot();
        let mut lines = snap.layers[0].clone();
        lines.id = 2;
        lines.plottype_expr = "Lines".into();
        snap.layers.push(lines);
        let ctx = egui::Context::default();
        let mut graph = sample_graph();
        let mut model = EditorModel::new();
        model.apply_server_message(&ServerMessage::SyncEditorState { state: snap });
        let mut frame = |events: Vec<egui::Event>| {
            let input = egui::RawInput { events, ..Default::default() };
            let mut actions = Vec::new();
            let mut out = ctx.run_ui(input, |ui| {
                egui::Panel::right("editor").exact_size(268.0).show(ui, |ui| {
                    actions = draw_editor_panel(ui, &mut model, &mut graph);
                });
            });
            out.textures_delta.clear();
            (out.shapes, actions)
        };
        // Find the grip of the first row (its dots) and the title of the second row.
        let (shapes, _) = frame(vec![]);
        let text_pos = |label: &str| {
            shapes.iter().find_map(|cs| match &cs.shape {
                egui::Shape::Text(t) if t.galley.text() == label => Some(t.visual_bounding_rect().center()),
                _ => None,
            })
        };
        let first = text_pos("#1 Scatter").expect("first layer row");
        let second = text_pos("#2 Lines").expect("second layer row");
        let grip_x = shapes
            .iter()
            .filter_map(|cs| match &cs.shape {
                egui::Shape::Circle(c) if (c.center.y - first.y).abs() < 10.0 && c.radius < 2.0 => Some(c.center.x),
                _ => None,
            })
            .fold(f32::INFINITY, f32::min);
        assert!(grip_x.is_finite(), "first row has a grip");
        let grip = egui::pos2(grip_x + 1.0, first.y);
        let button = |pos, pressed| egui::Event::PointerButton {
            pos,
            button: egui::PointerButton::Primary,
            pressed,
            modifiers: Default::default(),
        };
        frame(vec![egui::Event::PointerMoved(grip)]);
        frame(vec![button(grip, true)]);
        for step in 1..=6 {
            let y = first.y + (second.y - first.y) * step as f32 / 6.0;
            frame(vec![egui::Event::PointerMoved(egui::pos2(second.x, y))]);
        }
        let (_, actions) = frame(vec![button(egui::pos2(second.x, second.y), false)]);
        let moved = actions.iter().any(|a| {
            matches!(
                a,
                EditorAction::Send(ClientMessage::EditorCommand {
                    command: EditorCommand::MoveLayer { layer_id: 1, delta: 1 }
                })
            )
        });
        assert!(moved, "expected layer 1 to move down by one, got {actions:?}");
    }

    #[test]
    fn every_tab_fits_the_default_panel_width() {
        // Content wider than the panel makes egui widen it every frame, so the user cannot shrink it.
        let mut snap = sample_snapshot();
        snap.scales = vec![(
            "color".into(),
            vec![(
                "categories".into(),
                EditorEntryValue { expr: "[\"alpha\", \"beta\"]".into(), is_literal: true },
            )],
        )];
        let mut graph = sample_graph();
        if let Some(ax) = graph.axes.get_mut(&10) {
            ax.limits = [-0.4, 0.3, 10.9, 2.3];
        }
        let default_w = 268.0;
        let mut too_wide = Vec::new();
        for tab in [
            EditorTab::Layers,
            EditorTab::AxesScales,
            EditorTab::Annotations,
            EditorTab::Style,
            EditorTab::Inspector,
            EditorTab::Code,
        ] {
            let ctx = egui::Context::default();
            let mut model = EditorModel::new();
            model.apply_server_message(&ServerMessage::SyncEditorState { state: snap.clone() });
            model.active_tab = tab;
            model.selected_layer = Some(1);
            let mut width = 0.0;
            for _ in 0..4 {
                let mut out = ctx.run_ui(egui::RawInput::default(), |ui| {
                    width = egui::Panel::right("editor")
                        .resizable(true)
                        .default_size(default_w)
                        .min_size(225.0)
                        .max_size(420.0)
                        .show(ui, |ui| {
                            let _ = draw_editor_panel(ui, &mut model, &mut graph);
                        })
                        .response
                        .rect
                        .width();
                });
                out.textures_delta.clear();
            }
            if width > default_w + 1.0 {
                too_wide.push((tab, width));
            }
        }
        assert!(too_wide.is_empty(), "tabs wider than the default panel: {too_wide:?}");
    }

    #[test]
    fn editor_text_has_no_missing_glyphs() {
        // Every non-ASCII character in the editor source must exist in egui's default fonts;
        // a missing one renders as an empty box (tofu).
        let ctx = egui::Context::default();
        ctx.run_ui(egui::RawInput::default(), |_| {})
            .textures_delta
            .clear();
        let sources = [
            include_str!("panels.rs"),
            include_str!("widgets.rs"),
            include_str!("model.rs"),
        ];
        let font = egui::FontId::proportional(13.0);
        let missing: Vec<char> = sources
            .iter()
            .flat_map(|src| src.lines())
            .filter(|line| !line.trim_start().starts_with("//"))
            .flat_map(|line| line.chars())
            .filter(|c| !c.is_ascii())
            .filter(|&c| !ctx.fonts_mut(|f| f.has_glyph(&font, c)))
            .collect();
        assert!(missing.is_empty(), "glyphs missing from default fonts: {missing:?}");
    }

    #[test]
    fn default_fonts_resolve_ui_glyphs() {
        let ctx = egui::Context::default();
        let mut graph = sample_graph();
        let mut model = EditorModel::new();
        model.apply_server_message(&ServerMessage::SyncEditorState {
            state: sample_snapshot(),
        });
        let mut output = ctx.run_ui(egui::RawInput::default(), |ui| {
            egui::Panel::top("top").show(ui, |ui| {
                let _ = draw_toolbar(ui, &mut model, &graph, 120.0, 8.3);
            });
            egui::Panel::right("right").show(ui, |ui| {
                let _ = draw_editor_panel(ui, &mut model, &mut graph);
            });
        });
        let font_families = ctx.fonts(|f| !f.families().is_empty());
        assert!(font_families, "expected non-empty egui font families");
        let font_pixels: usize = output
            .textures_delta
            .set
            .iter()
            .filter_map(|(id, deltas)| match id {
                egui::TextureId::Managed(0) => Some(deltas),
                _ => None,
            })
            .flat_map(|deltas| deltas.iter())
            .map(|delta| match &delta.image {
                egui::ImageData::Color(ci) => {
                    assert!(ci.width() > 16 && ci.height() > 16);
                    ci.pixels.iter().filter(|p| p.a() > 0).count()
                }
            })
            .sum();
        output.textures_delta.clear();
        assert!(
            font_pixels > 1000,
            "expected rasterized font glyphs in font atlas, got {font_pixels} non-zero pixels"
        );
    }

    #[test]
    fn long_error_banner_wraps_without_widening_sidebar() {
        let ctx = egui::Context::default();
        let mut graph = sample_graph();
        let mut model = EditorModel::new();
        let mut snap = sample_snapshot();
        snap.error = Some(
            "Invalid input: Invalid x-limits (-0.6283185400806344, 13.194689154439807) for scale log10 which is defined on the interval 0.0 .. Inf (open)"
                .into(),
        );
        model.apply_server_message(&ServerMessage::SyncEditorState {
            state: snap.clone(),
        });

        let mut raw = egui::RawInput::default();
        raw.screen_rect = Some(egui::Rect::from_min_size(
            egui::pos2(0.0, 0.0),
            egui::vec2(900.0, 600.0),
        ));

        let mut panel_rect = egui::Rect::NOTHING;
        for _ in 0..2 {
            let mut out = ctx.run_ui(raw.clone(), |ui| {
                let resp = egui::Panel::right("wgpu_makie_editor")
                    .resizable(true)
                    .default_size(235.0)
                    .min_size(195.0)
                    .max_size(380.0)
                    .show(ui, |ui| {
                        let _ = draw_editor_panel(ui, &mut model, &mut graph);
                    });
                panel_rect = resp.response.rect;
            });
            out.textures_delta.clear();
        }
        assert!(
            panel_rect.width() <= 245.0,
            "expected right panel width <= 245.0 pt, got {}",
            panel_rect.width()
        );

        let err_text = snap.error.clone().unwrap();
        model.dismissed_error = Some(err_text);
        let mut central_with_dismissed = egui::Rect::NOTHING;
        let mut out_after = ctx.run_ui(raw, |ui| {
            egui::Panel::right("wgpu_makie_editor")
                .resizable(true)
                .default_size(235.0)
                .min_size(195.0)
                .max_size(380.0)
                .show(ui, |ui| {
                    let _ = draw_editor_panel(ui, &mut model, &mut graph);
                });
            central_with_dismissed = ui.available_rect_before_wrap();
        });
        out_after.textures_delta.clear();
        assert!(central_with_dismissed.width() >= 650.0);
    }
}

