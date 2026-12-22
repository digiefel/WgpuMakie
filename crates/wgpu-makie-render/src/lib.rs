pub mod gpu_resources;
mod cull;
mod layers;
mod oit;
pub mod renderer;
pub mod uniforms;

pub use renderer::{HeadlessRenderer, PendingPick, RenderError, RenderPipelines, WgpuRenderer};

#[cfg(test)]
mod tests {
    use super::*;
    use glam::Mat4;
    use wgpu_makie_proto::{
        CameraState, ColorSource, ColormapData, CoordSpace, LightState, LinesData, MeshData, MeshScatterData,
        PlotPayload, PointLightState, PrimitiveKind, ScalarOrBuffer, ScatterData, SceneState,
        ServerMessage, TypedBuffer, VolumeData, VoxelsData,
    };
    use wgpu_makie_scene::{camera::makie_ortho, SceneGraph};

    fn make_2d_scene() -> SceneState {
        let proj = makie_ortho(0.0, 10.0, 0.0, 10.0, -10_000.0, 10_000.0);
        SceneState {
            id: 1,
            parent: None,
            viewport: [0.0, 0.0, 200.0, 200.0],
            background: [1.0, 1.0, 1.0, 1.0],
            clear: true,
            visible: true,
            camera: CameraState {
                view: Mat4::IDENTITY.to_cols_array(),
                projection: proj,
                projectionview: proj,
                eyeposition: [0.0, 0.0, 1.0],
                resolution: [200.0, 200.0],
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
        }
    }

    #[test]
    fn headless_render_2d_lines_scatter_and_gpu_pick() {
        let mut hr = HeadlessRenderer::new().expect("headless wgpu init");
        let mut graph = SceneGraph::default();
        graph.apply(ServerMessage::Hello {
            protocol_version: 1,
            title: "Test".into(),
            size: [200, 200],
            px_per_unit: 1.0,
        });
        graph.apply(ServerMessage::UpsertScene {
            scene: make_2d_scene(),
        });
        let identity = Mat4::IDENTITY.to_cols_array();
        let nm = [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0];
        graph.apply(ServerMessage::UpsertPlot {
            plot: PlotPayload {
                id: 100,
                scene_id: 1,
                z_order: 1,
                visible: true,
                inspectable: true,
                overdraw: false,
                transparency: false,
                depth_shift: 0.0,
                space: CoordSpace::Data,
                markerspace: CoordSpace::Pixel,
                model: identity,
                world_normal_matrix: nm,
                clip_planes: vec![],
                primitive: PrimitiveKind::Lines(LinesData {
                    is_segments: false,
                    positions: TypedBuffer::from_f32(&[1.0, 1.0, 0.0, 9.0, 9.0, 0.0]),
                    colors: ColorSource::Uniform {
                        rgba: [0.0, 0.0, 1.0, 1.0],
                    },
                    linewidth: ScalarOrBuffer::Scalar1(4.0),
                    linecap: 2,
                    joinstyle: 0,
                    miter_limit: 4.0,
                    pattern: None,
                    pattern_length: 1.0,
                    colormap: None,
                }),
                inspector: None,
            },
        });
        graph.apply(ServerMessage::UpsertPlot {
            plot: PlotPayload {
                id: 200,
                scene_id: 1,
                z_order: 2,
                visible: true,
                inspectable: true,
                overdraw: false,
                transparency: false,
                depth_shift: -1e-4,
                space: CoordSpace::Data,
                markerspace: CoordSpace::Pixel,
                model: identity,
                world_normal_matrix: nm,
                clip_planes: vec![],
                primitive: PrimitiveKind::Scatter(ScatterData {
                    positions: TypedBuffer::from_f32(&[2.5, 5.0, 0.0, 7.5, 5.0, 0.0]),
                    colors: ColorSource::Uniform {
                        rgba: [1.0, 0.0, 0.0, 1.0],
                    },
                    quad_scale: ScalarOrBuffer::Scalar2([20.0, 20.0]),
                    quad_offset: ScalarOrBuffer::Scalar2([-10.0, -10.0]),
                    marker_offset: ScalarOrBuffer::Scalar3([0.0, 0.0, 0.0]),
                    rotation: ScalarOrBuffer::Scalar4([0.0, 0.0, 0.0, 1.0]),
                    sdf_uv: ScalarOrBuffer::Scalar4([0.0, 0.0, 1.0, 1.0]),
                    sdf_shape: 0,
                    strokewidth: 0.0,
                    strokecolor: ColorSource::Uniform {
                        rgba: [0.0, 0.0, 0.0, 1.0],
                    },
                    glowwidth: 0.0,
                    glowcolor: [0.0; 4],
                    billboard: false,
                    transform_marker: false,
                    f32c_scale: [1.0, 1.0, 1.0],
                    colormap: None,
                }),
                inspector: None,
            },
        });

        let rgba = hr.render_rgba8(&mut graph, 200, 200).unwrap();
        assert_eq!(rgba.len(), 200 * 200 * 4);
        let red_pixels = rgba
            .chunks_exact(4)
            .filter(|px| px[0] > 200 && px[1] < 50 && px[2] < 50)
            .count();
        let blue_pixels = rgba
            .chunks_exact(4)
            .filter(|px| px[2] > 200 && px[0] < 50 && px[1] < 50)
            .count();
        assert!(red_pixels > 100, "expected red scatter pixels, got {red_pixels}");
        assert!(blue_pixels > 50, "expected blue line pixels, got {blue_pixels}");

        // Pick scatter point #1 at (7.5, 5.0) => pixel (150, 100)
        let hits = hr.pick(&mut graph, 200, 200, 150, 100, 5).unwrap();
        assert!(!hits.is_empty(), "expected GPU pick hit");
        assert_eq!(hits[0], (200, 1));

        // Scatter quad #1 spans x=[140..160], y=[90..110]; test circular cutoff on (dx=r, dy=r) around a tiny 1x1 marker edge.
        graph.apply(ServerMessage::UpsertPlot {
            plot: PlotPayload {
                id: 300,
                scene_id: 1,
                z_order: 3,
                visible: true,
                inspectable: true,
                overdraw: false,
                transparency: false,
                depth_shift: -2e-4,
                space: CoordSpace::Data,
                markerspace: CoordSpace::Pixel,
                model: identity,
                world_normal_matrix: nm,
                clip_planes: vec![],
                primitive: PrimitiveKind::Scatter(ScatterData {
                    positions: TypedBuffer::from_f32(&[5.0, 8.0, 0.0]),
                    colors: ColorSource::Uniform {
                        rgba: [0.0, 1.0, 0.0, 1.0],
                    },
                    quad_scale: ScalarOrBuffer::Scalar2([2.0, 2.0]),
                    quad_offset: ScalarOrBuffer::Scalar2([-1.0, -1.0]),
                    marker_offset: ScalarOrBuffer::Scalar3([0.0, 0.0, 0.0]),
                    rotation: ScalarOrBuffer::Scalar4([0.0, 0.0, 0.0, 1.0]),
                    sdf_uv: ScalarOrBuffer::Scalar4([0.0, 0.0, 1.0, 1.0]),
                    sdf_shape: 0,
                    strokewidth: 0.0,
                    strokecolor: ColorSource::Uniform {
                        rgba: [0.0, 0.0, 0.0, 1.0],
                    },
                    glowwidth: 0.0,
                    glowcolor: [0.0; 4],
                    billboard: false,
                    transform_marker: false,
                    f32c_scale: [1.0, 1.0, 1.0],
                    colormap: None,
                }),
                inspector: None,
            },
        });
        // Point 300 sits at pixel (100, 160), radius 1 px -> pixels inside x=[99..100], y=[159..160].
        // Query at (95, 155) with range 4: corner distance is sqrt(4^2 + 4^2) = 5.66 > 4 (must miss).
        let corner_miss = hr.pick(&mut graph, 200, 200, 95, 155, 4).unwrap();
        assert!(
            corner_miss.iter().all(|(pid, _)| *pid != 300),
            "expected circular pick cutoff to reject diagonal corner hit, got {corner_miss:?}"
        );
        // Query at (96, 159) with range 4: distance from pixel (99, 160) is sqrt(9 + 1) <= 4 (must hit).
        let circle_hit = hr.pick(&mut graph, 200, 200, 96, 159, 4).unwrap();
        assert_eq!(circle_hit.first().copied(), Some((300, 0)));
    }

    #[test]
    fn headless_render_3d_shaded_mesh() {
        let mut hr = HeadlessRenderer::new().expect("headless wgpu init");
        let mut graph = SceneGraph::default();
        graph.apply(ServerMessage::Hello {
            protocol_version: 1,
            title: "3D".into(),
            size: [160, 160],
            px_per_unit: 1.0,
        });
        let eye = glam::Vec3::new(2.0, 2.0, 2.0);
        let look = glam::Vec3::ZERO;
        let view = Mat4::look_at_rh(eye, look, glam::Vec3::Z);
        let proj = Mat4::perspective_rh_gl(45f32.to_radians(), 1.0, 0.1, 20.0);
        let pv = proj * view;
        graph.apply(ServerMessage::UpsertScene {
            scene: SceneState {
                id: 1,
                parent: None,
                viewport: [0.0, 0.0, 160.0, 160.0],
                background: [0.95, 0.95, 0.95, 1.0],
                clear: true,
                visible: true,
                camera: wgpu_makie_proto::CameraState {
                    view: view.to_cols_array(),
                    projection: proj.to_cols_array(),
                    projectionview: pv.to_cols_array(),
                    eyeposition: eye.to_array(),
                    resolution: [160.0, 160.0],
                    is_3d: true,
                    lookat: look.to_array(),
                    upvector: [0.0, 0.0, 1.0],
                    fov: 45.0,
                    near: 0.1,
                    far: 20.0,
                },
                lights: wgpu_makie_proto::LightState {
                    ambient: [0.4, 0.4, 0.4],
                    dir_color: [0.8, 0.8, 0.8],
                    dir_direction: [-1.0, -1.0, -1.0],
                    camera_relative: true,
                    dir_lights: vec![],
                    point_lights: vec![],
                },
            },
        });
        graph.apply(ServerMessage::UpsertPlot {
            plot: PlotPayload {
                id: 300,
                scene_id: 1,
                z_order: 1,
                visible: true,
                inspectable: true,
                overdraw: false,
                transparency: false,
                depth_shift: 0.0,
                space: CoordSpace::Data,
                markerspace: CoordSpace::Data,
                model: Mat4::IDENTITY.to_cols_array(),
                world_normal_matrix: [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0],
                clip_planes: vec![],
                primitive: PrimitiveKind::Mesh(MeshData {
                    positions: TypedBuffer::from_f32(&[
                        -0.8, -0.8, 0.0, 0.8, -0.8, 0.0, 0.0, 0.8, 0.5,
                    ]),
                    faces: TypedBuffer::from_u32(&[0, 1, 2]),
                    normals: Some(TypedBuffer::from_f32(&[
                        0.0, 0.0, 1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 1.0,
                    ])),
                    uvs: None,
                    colors: ColorSource::Uniform {
                        rgba: [0.1, 0.6, 0.2, 1.0],
                    },
                    colormap: None,
                    uv_transform: [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0],
                    shading: true,
                    diffuse: [0.7, 0.7, 0.7],
                    specular: [0.2, 0.2, 0.2],
                    shininess: 32.0,
                    backlight: 0.5,
                    interpolate_in_fragment: false,
                }),
                inspector: None,
            },
        });
        let rgba = hr.render_rgba8(&mut graph, 160, 160).unwrap();
        let green_pixels = rgba
            .chunks_exact(4)
            .filter(|px| px[1] > px[0].saturating_add(20) && px[1] > px[2].saturating_add(20))
            .count();
        assert!(green_pixels > 200, "expected shaded green 3D triangle pixels, got {green_pixels}");
    }

    #[test]
    fn headless_1m_lod_render_and_60hz_streaming() {
        let mut hr = HeadlessRenderer::new().expect("headless wgpu init");
        let mut graph = SceneGraph::default();
        graph.apply(ServerMessage::Hello {
            protocol_version: 1,
            title: "LOD & Stream".into(),
            size: [320, 200],
            px_per_unit: 1.0,
        });
        let proj = Mat4::orthographic_rh_gl(0.0, 100.0, -5.0, 5.0, -10.0, 10.0);
        graph.apply(ServerMessage::UpsertScene {
            scene: SceneState {
                id: 1,
                parent: None,
                viewport: [0.0, 0.0, 320.0, 200.0],
                background: [1.0, 1.0, 1.0, 1.0],
                clear: true,
                visible: true,
                camera: wgpu_makie_proto::CameraState {
                    view: Mat4::IDENTITY.to_cols_array(),
                    projection: proj.to_cols_array(),
                    projectionview: proj.to_cols_array(),
                    eyeposition: [0.0, 0.0, 5.0],
                    resolution: [320.0, 200.0],
                    is_3d: false,
                    lookat: [0.0, 0.0, 0.0],
                    upvector: [0.0, 1.0, 0.0],
                    fov: 45.0,
                    near: -10.0,
                    far: 10.0,
                },
                lights: wgpu_makie_proto::LightState {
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
            axis: wgpu_makie_proto::AxisMeta {
                axis_id: 1,
                data_scene_id: 1,
                block_scene_id: 1,
                limits: [0.0, -5.0, 100.0, 5.0],
                reset_limits: [0.0, -5.0, 100.0, 5.0],
                xscale: wgpu_makie_proto::AxisScale::Linear,
                yscale: wgpu_makie_proto::AxisScale::Linear,
                xreversed: false,
                yreversed: false,
                rescaling: Default::default(),
                protrusions: [0.0; 4],
                xaxis_top: false,
                yaxis_right: false,
                linked_x: vec![],
                linked_y: vec![],
                makie_tick_plot_ids: vec![],
                custom_xticks: false,
                custom_yticks: false,
                xlabel: "x".into(),
                ylabel: "y".into(),
                title: "".into(),
                decorations: Default::default(),
            },
        });

        let n = 1_000_000usize;
        let mut pos = Vec::with_capacity(n * 3);
        for i in 0..n {
            let x = (i as f32) * (100.0 / n as f32);
            let y = if i == 500_000 { 4.5 } else { (x * 0.3).sin() };
            pos.extend_from_slice(&[x, y, 0.0]);
        }
        graph.apply(ServerMessage::UpsertPlot {
            plot: PlotPayload {
                id: 500,
                scene_id: 1,
                z_order: 1,
                visible: true,
                inspectable: true,
                overdraw: false,
                transparency: false,
                depth_shift: 0.0,
                space: CoordSpace::Data,
                markerspace: CoordSpace::Pixel,
                model: Mat4::IDENTITY.to_cols_array(),
                world_normal_matrix: [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0],
                clip_planes: vec![],
                primitive: PrimitiveKind::Lines(LinesData {
                    is_segments: false,
                    positions: TypedBuffer::from_f32(&pos),
                    colors: ColorSource::Uniform {
                        rgba: [0.1, 0.2, 0.8, 1.0],
                    },
                    linewidth: ScalarOrBuffer::Scalar1(2.0),
                    linecap: 0,
                    joinstyle: 0,
                    miter_limit: 4.0,
                    pattern: None,
                    pattern_length: 1.0,
                    colormap: None,
                }),
                inspector: None,
            },
        });
        let rgba = hr.render_rgba8(&mut graph, 320, 200).unwrap();
        assert!(rgba.chunks_exact(4).any(|px| px[2] > 150 && px[0] < 100));

        // Streaming plot (4096 points updated in place 60 times)
        let sn = 4096usize;
        let mut spos = vec![0.0f32; sn * 3];
        for i in 0..sn {
            spos[i * 3] = (i as f32) * (100.0 / sn as f32);
        }
        graph.apply(ServerMessage::UpsertPlot {
            plot: PlotPayload {
                id: 501,
                scene_id: 1,
                z_order: 2,
                visible: true,
                inspectable: true,
                overdraw: false,
                transparency: false,
                depth_shift: 0.0,
                space: CoordSpace::Data,
                markerspace: CoordSpace::Pixel,
                model: Mat4::IDENTITY.to_cols_array(),
                world_normal_matrix: [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0],
                clip_planes: vec![],
                primitive: PrimitiveKind::Lines(LinesData {
                    is_segments: false,
                    positions: TypedBuffer::from_f32(&spos),
                    colors: ColorSource::Uniform {
                        rgba: [0.9, 0.2, 0.1, 1.0],
                    },
                    linewidth: ScalarOrBuffer::Scalar1(2.0),
                    linecap: 0,
                    joinstyle: 0,
                    miter_limit: 4.0,
                    pattern: None,
                    pattern_length: 1.0,
                    colormap: None,
                }),
                inspector: None,
            },
        });
        let _ = hr.render_rgba8(&mut graph, 320, 200).unwrap();

        let t0 = std::time::Instant::now();
        for f in 0..60 {
            let phase = f as f32 * 0.1;
            for i in 0..sn {
                spos[i * 3 + 1] = 2.0 * (spos[i * 3] * 0.2 + phase).sin();
            }
            graph.apply(ServerMessage::UpdatePlotBuffer {
                id: 501,
                field: "positions".into(),
                offset_elems: 0,
                total_elems: (sn * 3) as u32,
                data: TypedBuffer::from_f32(&spos),
            });
            hr.renderer
                .prepare(&hr.device, &hr.queue, &mut graph, 320, 200);
        }
        let elapsed_ms = t0.elapsed().as_secs_f64() * 1000.0;
        assert!(elapsed_ms / 60.0 < 8.0, "streaming prepare avg {:.2} ms", elapsed_ms / 60.0);
    }

    // Two planes keep the part of the plots with x from 3 to 6, whether transparent or not.
    #[test]
    fn clip_planes_cut_lines_and_meshes_and_leave_out_markers() {
        for alpha in [1.0, 0.99] {
            let mut hr = HeadlessRenderer::new().expect("headless wgpu init");
            let mut graph = SceneGraph::default();
            graph.apply(ServerMessage::Hello { protocol_version: 1, title: "".into(), size: [200, 200], px_per_unit: 1.0 });
            graph.apply(ServerMessage::UpsertScene { scene: make_2d_scene() });
            let line = PrimitiveKind::Lines(LinesData {
                is_segments: false,
                positions: TypedBuffer::from_f32(&[1.0, 7.0, 0.0, 9.0, 7.0, 0.0]),
                colors: ColorSource::Uniform { rgba: [0.0, 0.0, 1.0, alpha] },
                linewidth: ScalarOrBuffer::Scalar1(10.0),
                linecap: 0,
                joinstyle: 0,
                miter_limit: 4.0,
                pattern: None,
                pattern_length: 1.0,
                colormap: None,
            });
            let markers = PrimitiveKind::Scatter(ScatterData {
                positions: TypedBuffer::from_f32(&[2.0, 3.0, 0.0, 4.5, 3.0, 0.0, 8.0, 3.0, 0.0]),
                colors: ColorSource::Uniform { rgba: [0.0, 0.0, 1.0, alpha] },
                quad_scale: ScalarOrBuffer::Scalar2([10.0; 2]),
                quad_offset: ScalarOrBuffer::Scalar2([-5.0; 2]),
                marker_offset: ScalarOrBuffer::Scalar3([0.0; 3]),
                rotation: ScalarOrBuffer::Scalar4([0.0, 0.0, 0.0, 1.0]),
                sdf_uv: ScalarOrBuffer::Scalar4([0.0, 0.0, 1.0, 1.0]),
                sdf_shape: 1,
                strokewidth: 0.0,
                strokecolor: ColorSource::Uniform { rgba: [0.0, 0.0, 0.0, 1.0] },
                glowwidth: 0.0,
                glowcolor: [0.0; 4],
                billboard: true,
                transform_marker: false,
                f32c_scale: [1.0; 3],
                colormap: None,
            });
            // A strip of two triangles from x = 1 to x = 9, drawn once as a mesh and once by a mesh scatter plot.
            let strip = |y: f32| TypedBuffer::from_f32(&[1.0, y - 0.4, 0.0, 9.0, y - 0.4, 0.0, 9.0, y + 0.4, 0.0, 1.0, y + 0.4, 0.0]);
            let faces = TypedBuffer::from_u32(&[0, 1, 2, 0, 2, 3]);
            let mesh = PrimitiveKind::Mesh(MeshData {
                positions: strip(9.0),
                faces: faces.clone(),
                normals: None,
                uvs: None,
                colors: ColorSource::Uniform { rgba: [0.0, 0.0, 1.0, alpha] },
                colormap: None,
                uv_transform: [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0],
                shading: false,
                diffuse: [1.0; 3],
                specular: [0.0; 3],
                shininess: 32.0,
                backlight: 0.0,
                interpolate_in_fragment: false,
            });
            let meshes = PrimitiveKind::MeshScatter(MeshScatterData {
                mesh_positions: strip(0.0),
                mesh_faces: faces,
                mesh_normals: None,
                mesh_uvs: None,
                instance_positions: TypedBuffer::from_f32(&[0.0, 1.0, 0.0]),
                instance_scales: ScalarOrBuffer::Scalar3([1.0; 3]),
                instance_rotations: ScalarOrBuffer::Scalar4([0.0, 0.0, 0.0, 1.0]),
                colors: ColorSource::Uniform { rgba: [0.0, 0.0, 1.0, alpha] },
                colormap: None,
                shading: false,
                diffuse: [1.0; 3],
                specular: [0.0; 3],
                shininess: 32.0,
                backlight: 0.0,
                transform_marker: false,
                f32c_scale: [1.0; 3],
            });
            for (id, primitive) in [(100, line), (101, markers), (102, mesh), (103, meshes)] {
                graph.apply(ServerMessage::UpsertPlot {
                    plot: PlotPayload {
                        id,
                        scene_id: 1,
                        z_order: 1,
                        visible: true,
                        inspectable: true,
                        overdraw: false,
                        transparency: false,
                        depth_shift: 0.0,
                        space: CoordSpace::Data,
                        markerspace: CoordSpace::Pixel,
                        model: Mat4::IDENTITY.to_cols_array(),
                        world_normal_matrix: [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0],
                        clip_planes: vec![[1.0, 0.0, 0.0, 3.0], [-1.0, 0.0, 0.0, -6.0]],
                        primitive,
                        inspector: None,
                    },
                });
            }
            let rgba = hr.render_rgba8(&mut graph, 200, 200).unwrap();
            // The scene shows x and y from 0 to 10, with y upwards.
            let blue = |x: f32, y: f32| rgba[4 * ((200.0 - 20.0 * y) as usize * 200 + (20.0 * x) as usize)] < 64;
            for (y, plot) in [(7.0, "the line"), (9.0, "the mesh"), (1.0, "the mesh scatter plot")] {
                assert_eq!([1.5, 2.8, 3.2, 4.5, 5.8, 6.2, 8.5].map(|x| blue(x, y)), [false, false, true, true, true, false, false], "{plot}");
            }
            assert_eq!([2.0, 4.5, 8.0].map(|x| blue(x, 3.0)), [false, true, false], "the markers");
        }
    }

    // Each of many points must keep its own place, colour and size.
    #[test]
    fn a_scatter_of_many_points_keeps_the_colour_and_size_of_each_point() {
        let mut hr = HeadlessRenderer::new().expect("headless wgpu init");
        let mut graph = SceneGraph::default();
        graph.apply(ServerMessage::Hello { protocol_version: 1, title: "".into(), size: [160, 160], px_per_unit: 1.0 });
        let mut scene = make_3d_scene(vec![]);
        let flat = Mat4::orthographic_rh_gl(0.0, 160.0, 0.0, 160.0, -10.0, 10.0).to_cols_array();
        (scene.camera.view, scene.camera.projection, scene.camera.projectionview) = (Mat4::IDENTITY.to_cols_array(), flat, flat);
        graph.apply(ServerMessage::UpsertScene { scene });
        // The first half of the points covers the left part in red, the second half the right part in blue, and the
        // points of the band between them have no size.
        let n = 400_000usize;
        let (mut positions, mut colors, mut sizes) = (vec![], vec![], vec![]);
        for i in 0..n {
            let left = i < n / 2;
            let k = i % (n / 2);
            let in_band = k % 8 >= 4;
            let across = (k / 8 % 60) as f32 + 0.5;
            let x = if in_band { 80.0 } else if left { 5.0 + across } else { 95.0 + across };
            positions.extend_from_slice(&[x, (k / 480 % 160) as f32 + 0.5, 0.0]);
            colors.extend_from_slice(if left { &[1.0f32, 0.0, 0.0, 1.0] } else { &[0.0, 0.0, 1.0, 1.0] });
            sizes.extend_from_slice(if in_band { &[0.0f32, 0.0] } else { &[2.0, 2.0] });
        }
        graph.apply(ServerMessage::UpsertPlot {
            plot: PlotPayload {
                id: 7,
                scene_id: 1,
                z_order: 1,
                visible: true,
                inspectable: true,
                overdraw: false,
                transparency: false,
                depth_shift: 0.0,
                space: CoordSpace::Data,
                markerspace: CoordSpace::Data,
                model: Mat4::IDENTITY.to_cols_array(),
                world_normal_matrix: [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0],
                clip_planes: vec![],
                primitive: PrimitiveKind::Scatter(ScatterData {
                    positions: TypedBuffer::from_f32(&positions),
                    colors: ColorSource::PerVertexRgba { data: TypedBuffer::from_f32(&colors) },
                    quad_scale: ScalarOrBuffer::Buffer { stride: 2, data: TypedBuffer::from_f32(&sizes) },
                    quad_offset: ScalarOrBuffer::Scalar2([-1.0, -1.0]),
                    marker_offset: ScalarOrBuffer::Scalar3([0.0; 3]),
                    rotation: ScalarOrBuffer::Scalar4([0.0, 0.0, 0.0, 1.0]),
                    sdf_uv: ScalarOrBuffer::Scalar4([0.0, 0.0, 1.0, 1.0]),
                    sdf_shape: 1,
                    strokewidth: 0.0,
                    strokecolor: ColorSource::Uniform { rgba: [0.0, 0.0, 0.0, 1.0] },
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
        let rgba = hr.render_rgba8(&mut graph, 160, 160).unwrap();
        let pixel = |x: usize, y: usize| &rgba[4 * (y * 160 + x)..][..3];
        for y in [20, 80, 140] {
            for x in [20, 35, 50] {
                assert_eq!(pixel(x, y), [255, 0, 0], "left, at {x}, {y}");
                assert_eq!(pixel(x + 90, y), [0, 0, 255], "right, at {}, {y}", x + 90);
            }
            assert_eq!(pixel(80, y), [255; 3], "the points without a size, at 80, {y}");
        }
    }

    /// A black line in front of a red marker that is drawn as a transparent plot. The pixels at the edge of the
    /// line belong to both, so they must be dark red.
    #[test]
    fn a_line_in_front_of_a_transparent_marker_has_smooth_edges() {
        let plot = |id: u64, transparency: bool, primitive: PrimitiveKind| PlotPayload {
            id,
            scene_id: 1,
            z_order: id as i32,
            visible: true,
            inspectable: true,
            overdraw: false,
            transparency,
            depth_shift: 0.0,
            space: CoordSpace::Data,
            markerspace: CoordSpace::Pixel,
            model: Mat4::IDENTITY.to_cols_array(),
            world_normal_matrix: [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0],
            clip_planes: vec![],
            primitive,
            inspector: None,
        };
        let marker = PrimitiveKind::Scatter(ScatterData {
            positions: TypedBuffer::from_f32(&[0.0; 3]),
            colors: ColorSource::Uniform { rgba: [1.0, 0.0, 0.0, 1.0] },
            quad_scale: ScalarOrBuffer::Scalar2([120.0; 2]),
            quad_offset: ScalarOrBuffer::Scalar2([-60.0; 2]),
            marker_offset: ScalarOrBuffer::Scalar3([0.0; 3]),
            rotation: ScalarOrBuffer::Scalar4([0.0, 0.0, 0.0, 1.0]),
            sdf_uv: ScalarOrBuffer::Scalar4([0.0, 0.0, 1.0, 1.0]),
            sdf_shape: 1,
            strokewidth: 0.0,
            strokecolor: ColorSource::Uniform { rgba: [0.0; 4] },
            glowwidth: 0.0,
            glowcolor: [0.0; 4],
            billboard: true,
            transform_marker: false,
            f32c_scale: [1.0; 3],
            colormap: None,
        });
        let line = PrimitiveKind::Lines(LinesData {
            is_segments: false,
            positions: TypedBuffer::from_f32(&[0.46, 0.02, 0.31, 0.06, 0.46, 0.11]),
            colors: ColorSource::Uniform { rgba: [0.0, 0.0, 0.0, 1.0] },
            linewidth: ScalarOrBuffer::Scalar1(5.0),
            linecap: 0,
            joinstyle: 0,
            miter_limit: 4.0,
            pattern: None,
            pattern_length: 1.0,
            colormap: None,
        });
        let mut graph = SceneGraph::default();
        graph.apply(ServerMessage::Hello { protocol_version: 1, title: "".into(), size: [160, 160], px_per_unit: 1.0 });
        graph.apply(ServerMessage::UpsertScene { scene: make_3d_scene(vec![]) });
        graph.apply(ServerMessage::UpsertPlot { plot: plot(1, false, line) });
        graph.apply(ServerMessage::UpsertPlot { plot: plot(2, true, marker) });
        let picture = HeadlessRenderer::new().expect("headless wgpu init").render_rgba8(&mut graph, 160, 160).unwrap();
        let count = |matches: fn(&[u8]) -> bool| picture.chunks_exact(4).filter(|pixel| matches(pixel)).count();
        assert!(count(|pixel| pixel[0] < 10) > 40, "the line is missing");
        let dark_red = count(|pixel| (30..225).contains(&pixel[0]) && pixel[1] < 10);
        assert!(dark_red > 20, "only {dark_red} pixels at the edge of the line are dark red");
    }

    #[test]
    fn leaving_out_hidden_pieces_keeps_the_picture() {
        check_3d_pictures(1.0);
    }

    /// Where pieces lie in one plane, the order of drawing decides which is on top.
    #[test]
    fn leaving_out_hidden_pieces_keeps_the_picture_of_a_plane() {
        check_3d_pictures(0.0);
    }

    fn check_3d_pictures(height: f32) {
        for (name, primitive, last) in crowded_plots(height) {
            let plot = |angle: f32, primitive: &PrimitiveKind| PlotPayload {
                id: 7,
                scene_id: 1,
                z_order: 1,
                visible: true,
                inspectable: true,
                overdraw: false,
                transparency: false,
                depth_shift: 0.0,
                space: CoordSpace::Data,
                markerspace: CoordSpace::Pixel,
                model: Mat4::from_rotation_y(angle).to_cols_array(),
                world_normal_matrix: [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0],
                clip_planes: vec![],
                primitive: primitive.clone(),
                inspector: None,
            };
            let start = || {
                let mut graph = SceneGraph::default();
                graph.apply(ServerMessage::Hello { protocol_version: 1, title: "".into(), size: [160, 160], px_per_unit: 1.0 });
                graph.apply(ServerMessage::UpsertScene { scene: make_3d_scene(vec![]) });
                (HeadlessRenderer::new().expect("headless wgpu init"), graph)
            };
            // The plot turns in one renderer. In the other one, each picture is the first, which has every piece.
            let (mut turning, mut graph) = start();
            for (angle, primitive) in [(0.0, &primitive), (0.3, &primitive), (0.6, &primitive), (3.0, &primitive), (3.0, &last)] {
                graph.apply(ServerMessage::UpsertPlot { plot: plot(angle, primitive) });
                let picture = turning.render_rgba8(&mut graph, 160, 160).unwrap();
                let (mut fresh, mut whole) = start();
                whole.apply(ServerMessage::UpsertPlot { plot: plot(angle, primitive) });
                let expected = fresh.render_rgba8(&mut whole, 160, 160).unwrap();
                let drawn = expected.chunks_exact(4).filter(|pixel| pixel[..3] != [255; 3]).count();
                assert!(drawn > 1_500, "{name} fill only {drawn} pixels");
                let different = picture.chunks_exact(4).zip(expected.chunks_exact(4)).filter(|(p, q)| p != q).count();
                assert_eq!(different, 0, "{name}, turned by {angle}");
            }
        }
    }

    /// Plots of each kind with enough pieces to leave out the hidden ones, in a cube of side 1.2 whose height is
    /// multiplied by `height`. The second of each pair has as many pieces as the first, but may have others.
    fn crowded_plots(height: f32) -> Vec<(&'static str, PrimitiveKind, PrimitiveKind)> {
        let n = 60_000usize;
        let mut state = 1u64;
        let mut random = || {
            state = state.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
            (state >> 40) as f32 / (1u64 << 24) as f32
        };
        let positions = TypedBuffer::from_f32(&(0..3 * n).map(|k| if k % 3 == 2 { height } else { 1.0 } * (1.2 * random() - 0.6)).collect::<Vec<_>>());
        let colors = ColorSource::PerVertexRgba { data: TypedBuffer::from_f32(&(0..4 * n).map(|k| if k % 4 == 3 { 1.0 } else { random() }).collect::<Vec<_>>()) };
        let sizes: Vec<f32> = (0..n).map(|_| 2.0 + 14.0 * random()).collect();
        let pairs = |scale: f32| ScalarOrBuffer::Buffer { stride: 2, data: TypedBuffer::from_f32(&sizes.iter().flat_map(|size| [scale * size; 2]).collect::<Vec<_>>()) };
        let turns = |n: usize| (0..n).flat_map(|k| [0.0, 0.0, (0.01 * k as f32).sin(), (0.01 * k as f32).cos()]).collect::<Vec<_>>();
        let turned = ScalarOrBuffer::Buffer { stride: 4, data: TypedBuffer::from_f32(&turns(n)) };
        let markers = PrimitiveKind::Scatter(ScatterData {
            positions: positions.clone(),
            colors: colors.clone(),
            quad_scale: pairs(1.0),
            quad_offset: pairs(-0.5),
            marker_offset: ScalarOrBuffer::Scalar3([0.0; 3]),
            rotation: turned.clone(),
            sdf_uv: ScalarOrBuffer::Scalar4([0.0, 0.0, 1.0, 1.0]),
            sdf_shape: 1,
            strokewidth: 1.0,
            strokecolor: ColorSource::Uniform { rgba: [0.0, 0.0, 0.0, 1.0] },
            glowwidth: 0.0,
            glowcolor: [0.0; 4],
            billboard: true,
            transform_marker: false,
            f32c_scale: [1.0; 3],
            colormap: None,
        });
        let line = PrimitiveKind::Lines(LinesData {
            is_segments: false,
            positions: positions.clone(),
            colors: colors.clone(),
            linewidth: ScalarOrBuffer::Scalar1(3.0),
            linecap: 0,
            joinstyle: 0,
            miter_limit: 4.0,
            pattern: None,
            pattern_length: 1.0,
            colormap: None,
        });
        let meshes = PrimitiveKind::MeshScatter(MeshScatterData {
            mesh_positions: TypedBuffer::from_f32(&[-0.03, -0.03, 0.0, 0.03, -0.03, 0.0, 0.0, 0.03, 0.0, 0.0, 0.0, 0.05]),
            mesh_faces: TypedBuffer::from_u32(&[0, 1, 2, 0, 1, 3, 1, 2, 3, 2, 0, 3]),
            mesh_normals: None,
            mesh_uvs: None,
            instance_positions: positions,
            instance_scales: ScalarOrBuffer::Scalar3([1.0; 3]),
            instance_rotations: turned,
            colors,
            colormap: None,
            shading: false,
            diffuse: [1.0; 3],
            specular: [0.0; 3],
            shininess: 32.0,
            backlight: 0.0,
            transform_marker: false,
            f32c_scale: [1.0; 3],
        });
        // Forty waves behind each other, each of 81 x 81 corners.
        let (mut corners, mut faces) = (vec![], vec![]);
        for wave in 0..40u32 {
            for k in 0..81 * 81u32 {
                let (x, y) = ((k % 81) as f32 / 80.0, (k / 81) as f32 / 80.0);
                corners.extend_from_slice(&[1.2 * x - 0.6, 1.2 * y - 0.6, height * (0.03 * wave as f32 - 0.6 + 0.05 * (9.0 * x + 5.0 * y).sin())]);
                if k % 81 < 80 && k / 81 < 80 {
                    let k = k + wave * 81 * 81;
                    faces.extend_from_slice(&[k, k + 1, k + 82, k, k + 82, k + 81]);
                }
            }
        }
        // Waves that follow each other have very different colours, so a hole in one of them shows.
        let shades: Vec<f32> = (0..corners.len() / 3).map(|k| k / (81 * 81)).flat_map(|wave| [(wave % 2) as f32, (wave / 2 % 2) as f32, wave as f32 / 40.0, 1.0]).collect();
        let mesh = |corners: &[f32], faces: &[u32], shades: &[f32]| PrimitiveKind::Mesh(MeshData {
            positions: TypedBuffer::from_f32(corners),
            faces: TypedBuffer::from_u32(faces),
            normals: None,
            uvs: None,
            colors: ColorSource::PerVertexRgba { data: TypedBuffer::from_f32(shades) },
            colormap: None,
            uv_transform: [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0],
            shading: false,
            diffuse: [1.0; 3],
            specular: [0.0; 3],
            shininess: 32.0,
            backlight: 0.0,
            interpolate_in_fragment: false,
        });
        // At the end, the lower waves of the mesh go away, and it still has as many triangles.
        let upper: Vec<u32> = faces.iter().map(|&k| if k < 20 * 81 * 81 { k + 20 * 81 * 81 } else { k }).collect();
        let (mut hexagons, mut parts, mut paints) = (vec![], vec![], vec![]);
        for k in 0..40_000u32 {
            let (at, paint) = ([(); 3].map(|_| 1.2 * random() - 0.6), [(); 3].map(|_| random()));
            for corner in 0..6 {
                let turn = std::f32::consts::FRAC_PI_3 * corner as f32;
                hexagons.extend_from_slice(&[at[0] + 0.03 * turn.cos(), at[1] + 0.03 * turn.sin(), height * at[2]]);
                paints.extend_from_slice(&[paint[0], paint[1], paint[2], 1.0]);
            }
            parts.extend((1..5).flat_map(|corner| [6 * k, 6 * k + corner, 6 * k + corner + 1]));
        }
        let polygons = mesh(&hexagons, &parts, &paints);
        let (mesh, upper) = (mesh(&corners, &faces, &shades), mesh(&corners, &upper, &shades));
        vec![("markers", markers.clone(), markers), ("polygons", polygons.clone(), polygons), ("a line", line.clone(), line), ("meshes", meshes.clone(), meshes), ("a mesh", mesh, upper)]
    }

    #[test]
    fn leaving_out_hidden_pieces_keeps_the_picture_in_2d() {
        check_2d_pictures(false);
    }

    #[test]
    fn transparent_plots_look_the_same_in_2d() {
        check_2d_pictures(true);
    }

    /// Compare pictures of a large plot among others. In a 2D axis, all plots have the same depth, and the
    /// order of drawing decides what is on top.
    fn check_2d_pictures(transparency: bool) {
        let plot = |id: u64, z_order: i32, at: [f32; 3], primitive: &PrimitiveKind| PlotPayload {
            id,
            scene_id: 1,
            z_order,
            visible: true,
            inspectable: true,
            overdraw: false,
            transparency: false,
            depth_shift: 0.0,
            space: CoordSpace::Data,
            markerspace: CoordSpace::Pixel,
            model: (Mat4::from_translation(at.into()) * Mat4::from_scale(glam::Vec3::splat(6.0))).to_cols_array(),
            world_normal_matrix: [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0],
            clip_planes: vec![],
            primitive: primitive.clone(),
            inspector: None,
        };
        let positions = |n: usize| TypedBuffer::from_f32(&(0..n).flat_map(|k| [0.6 * (0.7 * k as f32).cos(), 0.6 * (1.1 * k as f32).sin(), 0.0]).collect::<Vec<_>>());
        let circles = |alpha: f32| PrimitiveKind::Scatter(ScatterData {
            positions: positions(40),
            colors: ColorSource::Uniform { rgba: [0.9, 0.1, 0.1, alpha] },
            quad_scale: ScalarOrBuffer::Scalar2([24.0; 2]),
            quad_offset: ScalarOrBuffer::Scalar2([-12.0; 2]),
            marker_offset: ScalarOrBuffer::Scalar3([0.0; 3]),
            rotation: ScalarOrBuffer::Scalar4([0.0, 0.0, 0.0, 1.0]),
            sdf_uv: ScalarOrBuffer::Scalar4([0.0, 0.0, 1.0, 1.0]),
            sdf_shape: 0,
            strokewidth: 0.0,
            strokecolor: ColorSource::Uniform { rgba: [0.0; 4] },
            glowwidth: 0.0,
            glowcolor: [0.0; 4],
            billboard: true,
            transform_marker: false,
            f32c_scale: [1.0; 3],
            colormap: None,
        });
        let line = PrimitiveKind::Lines(LinesData {
            is_segments: false,
            positions: positions(30),
            colors: ColorSource::Uniform { rgba: [0.0, 0.0, 0.0, 1.0] },
            linewidth: ScalarOrBuffer::Scalar1(2.5),
            linecap: 0,
            joinstyle: 0,
            miter_limit: 4.0,
            pattern: None,
            pattern_length: 1.0,
            colormap: None,
        });
        // A mesh scatter plot isn't flat, so an axis with one is drawn in the order of its plots, and whole.
        let elsewhere = PrimitiveKind::MeshScatter(MeshScatterData {
            mesh_positions: TypedBuffer::from_f32(&[0.0, 0.0, 0.0, 0.1, 0.0, 0.0, 0.0, 0.1, 0.1]),
            mesh_faces: TypedBuffer::from_u32(&[0, 1, 2]),
            mesh_normals: None,
            mesh_uvs: None,
            instance_positions: TypedBuffer::from_f32(&[50.0, 50.0, 0.0]),
            instance_scales: ScalarOrBuffer::Scalar3([1.0; 3]),
            instance_rotations: ScalarOrBuffer::Scalar4([0.0, 0.0, 0.0, 1.0]),
            colors: ColorSource::Uniform { rgba: [0.0, 0.0, 0.0, 1.0] },
            colormap: None,
            shading: false,
            diffuse: [1.0; 3],
            specular: [0.0; 3],
            shininess: 32.0,
            backlight: 0.0,
            transform_marker: false,
            f32c_scale: [1.0; 3],
        });
        for (name, primitive, _) in crowded_plots(0.0).into_iter().filter(|(name, ..)| *name != "meshes") {
            let start = || {
                let mut graph = SceneGraph::default();
                graph.apply(ServerMessage::Hello { protocol_version: 1, title: "".into(), size: [200, 200], px_per_unit: 1.0 });
                graph.apply(ServerMessage::UpsertScene { scene: make_2d_scene() });
                (HeadlessRenderer::new().expect("headless wgpu init"), graph)
            };
            let (mut renderer, mut graph) = start();
            // The mesh of the last plot covers the others in the second picture, and is gone in the third.
            for (x, cover) in [(5.0, 3.0), (5.2, 5.0), (5.4, 20.0), (4.0, 3.0)] {
                let plots = [
                    plot(1, 0, [x, 5.0, 0.0], &line),
                    PlotPayload { transparency, ..plot(2, 1, [x, 5.0, 0.0], &primitive) },
                    plot(3, 2, [5.0, 5.0, 0.0], &circles(0.5)),
                    plot(4, 3, [5.0, 5.0, 0.0], &line),
                    // Drawn last, but behind the others.
                    plot(5, 4, [5.0, 5.0, -5.0], &circles(1.0)),
                    plot(6, 5, [cover, 7.0, 0.0], &circles(1.0)),
                ];
                for plot in plots.clone() {
                    graph.apply(ServerMessage::UpsertPlot { plot });
                }
                let picture = renderer.render_rgba8(&mut graph, 200, 200).unwrap();
                let (mut fresh, mut whole) = start();
                for plot in plots.into_iter().chain([plot(9, 9, [0.0; 3], &elsewhere)]) {
                    whole.apply(ServerMessage::UpsertPlot { plot });
                }
                let expected = fresh.render_rgba8(&mut whole, 200, 200).unwrap();
                let different = picture.chunks_exact(4).zip(expected.chunks_exact(4)).filter(|(p, q)| p.iter().zip(*q).any(|(p, q)| p.abs_diff(*q) > 1)).count();
                assert_eq!(different, 0, "{name}, transparent: {transparency}, at {x}");
            }
            if !transparency {
                let [drawn, all] = renderer.renderer.count_drawn(&renderer.device, &renderer.queue, 2).expect("hidden pieces are left out");
                assert!(4 * drawn < 3 * all, "{name}: {drawn} of {all} pieces are drawn");
            }
        }
    }

    /// A mesh of 2,145 pieces, close to the fewest that a mesh is cut into.
    #[test]
    fn a_mesh_of_few_pieces_stays_in_the_picture() {
        let Some((_, PrimitiveKind::Mesh(mesh), _)) = crowded_plots(1.0).pop() else { panic!("the last plot is a mesh") };
        let faces = mesh.faces.as_u8_slice()[..12 * 137_280].to_vec();
        let mesh = MeshData { faces: TypedBuffer::from_u32(&bytemuck::pod_collect_to_vec::<u8, u32>(&faces)), ..mesh };
        let mut graph = SceneGraph::default();
        graph.apply(ServerMessage::Hello { protocol_version: 1, title: "".into(), size: [160, 160], px_per_unit: 1.0 });
        graph.apply(ServerMessage::UpsertScene { scene: make_3d_scene(vec![]) });
        let plot = PlotPayload {
            id: 7,
            scene_id: 1,
            z_order: 1,
            visible: true,
            inspectable: true,
            overdraw: false,
            transparency: false,
            depth_shift: 0.0,
            space: CoordSpace::Data,
            markerspace: CoordSpace::Pixel,
            model: Mat4::IDENTITY.to_cols_array(),
            world_normal_matrix: [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0],
            clip_planes: vec![],
            primitive: PrimitiveKind::Mesh(mesh),
            inspector: None,
        };
        graph.apply(ServerMessage::UpsertPlot { plot });
        let mut renderer = HeadlessRenderer::new().expect("headless wgpu init");
        let first = renderer.render_rgba8(&mut graph, 160, 160).unwrap();
        assert!(first.chunks_exact(4).filter(|pixel| pixel[..3] != [255; 3]).count() > 2_000);
        for _ in 0..2 {
            assert!(renderer.render_rgba8(&mut graph, 160, 160).unwrap() == first, "the picture changes from one frame to the next");
        }
    }

    #[test]
    fn markers_show_their_shape_stroke_and_order() {
        let circle = |rgba: [f32; 4]| ScatterData {
            positions: TypedBuffer::from_f32(&[5.0, 5.0, 0.0]),
            colors: ColorSource::Uniform { rgba },
            quad_scale: ScalarOrBuffer::Scalar2([80.0; 2]),
            quad_offset: ScalarOrBuffer::Scalar2([-40.0; 2]),
            marker_offset: ScalarOrBuffer::Scalar3([0.0; 3]),
            rotation: ScalarOrBuffer::Scalar4([0.0, 0.0, 0.0, 1.0]),
            sdf_uv: ScalarOrBuffer::Scalar4([0.0, 0.0, 1.0, 1.0]),
            sdf_shape: 0,
            strokewidth: 0.0,
            strokecolor: ColorSource::Uniform { rgba: [0.0, 0.0, 0.0, 1.0] },
            glowwidth: 0.0,
            glowcolor: [0.0; 4],
            billboard: true,
            transform_marker: false,
            f32c_scale: [1.0; 3],
            colormap: None,
        };
        let plot = |id: u64, height: f32, data: ScatterData| PlotPayload {
            id,
            scene_id: 1,
            z_order: id as i32,
            visible: true,
            inspectable: true,
            overdraw: false,
            transparency: false,
            depth_shift: 0.0,
            space: CoordSpace::Data,
            markerspace: CoordSpace::Pixel,
            model: Mat4::from_translation(glam::Vec3::new(0.0, 0.0, height)).to_cols_array(),
            world_normal_matrix: [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0],
            clip_planes: vec![],
            primitive: PrimitiveKind::Scatter(data),
            inspector: None,
        };
        // The colours at the centre of the picture and at a point `[right, up]` from it, in pixels.
        let colors = |plots: Vec<PlotPayload>, [right, up]: [i32; 2]| {
            let mut graph = SceneGraph::default();
            graph.apply(ServerMessage::Hello { protocol_version: 1, title: "".into(), size: [200, 200], px_per_unit: 1.0 });
            graph.apply(ServerMessage::UpsertScene { scene: make_2d_scene() });
            for plot in plots {
                graph.apply(ServerMessage::UpsertPlot { plot });
            }
            let picture = HeadlessRenderer::new().expect("headless wgpu init").render_rgba8(&mut graph, 200, 200).unwrap();
            [[100, 100], [100 + right, 100 - up]].map(|[x, y]| {
                let at = 4 * (200 * y + x) as usize;
                [0, 1, 2].map(|k| picture[at + k] > 200)
            })
        };
        let (red, green, black, white) = ([true, false, false], [false, true, false], [false; 3], [true; 3]);
        // A plot below a half-transparent one shows through it, even if it is added later.
        let below = colors(vec![plot(1, 0.0, circle([1.0, 0.0, 0.0, 0.1])), plot(2, -5.0, circle([0.0, 1.0, 0.0, 1.0]))], [0, 0]);
        assert_eq!(below[0], green, "a green circle under a faint red one");
        // `overdraw` shows a plot that lies behind another, and doesn't hide later plots.
        let label = PlotPayload { overdraw: true, depth_shift: 0.1, ..plot(2, 0.0, circle([1.0, 0.0, 0.0, 1.0])) };
        for transparency in [false, true] {
            let label = PlotPayload { transparency, ..label.clone() };
            assert_eq!(colors(vec![plot(1, 0.0, circle([0.0, 1.0, 0.0, 1.0])), label], [0, 0])[0], red, "overdraw, transparent: {transparency}");
        }
        // A marker whose value is missing keeps its stroke.
        let missing = ScatterData {
            colors: ColorSource::PerVertexScalar { data: TypedBuffer::from_f32(&[f32::NAN]) },
            colormap: Some(ColormapData {
                name: None,
                rgba: TypedBuffer::from_u8(vec![255; 8]),
                range: [0.0, 1.0],
                nearest: false,
                lowclip: [1.0; 4],
                highclip: [1.0; 4],
                nan_color: [0.0; 4],
            }),
            strokewidth: 10.0,
            ..circle([1.0; 4])
        };
        assert_eq!(colors(vec![plot(1, 0.0, missing)], [45, 0]), [white, black], "a marker without a value");
        let ellipse = ScatterData { sdf_shape: 5, quad_scale: ScalarOrBuffer::Scalar2([80.0, 30.0]), quad_offset: ScalarOrBuffer::Scalar2([-40.0, -15.0]), ..circle([1.0, 0.0, 0.0, 1.0]) };
        assert_eq!(colors(vec![plot(1, 0.0, ellipse.clone())], [35, 0]), [red, red], "an ellipse");
        assert_eq!(colors(vec![plot(1, 0.0, ellipse)], [32, 11])[1], white, "beside an ellipse");
    }

    fn make_3d_scene(point_lights: Vec<PointLightState>) -> SceneState {
        let eye = glam::Vec3::new(2.4, 2.2, 2.0);
        let look = glam::Vec3::ZERO;
        let view = Mat4::look_at_rh(eye, look, glam::Vec3::Z);
        let proj = Mat4::perspective_rh_gl(45f32.to_radians(), 1.0, 0.1, 20.0);
        let pv = proj * view;
        SceneState {
            id: 1,
            parent: None,
            viewport: [0.0, 0.0, 160.0, 160.0],
            background: [1.0, 1.0, 1.0, 1.0],
            clear: true,
            visible: true,
            camera: CameraState {
                view: view.to_cols_array(),
                projection: proj.to_cols_array(),
                projectionview: pv.to_cols_array(),
                eyeposition: eye.to_array(),
                resolution: [160.0, 160.0],
                is_3d: true,
                lookat: look.to_array(),
                upvector: [0.0, 0.0, 1.0],
                fov: 45.0,
                near: 0.1,
                far: 20.0,
            },
            lights: LightState {
                ambient: [0.25, 0.25, 0.25],
                dir_color: [0.7, 0.7, 0.7],
                dir_direction: [-1.0, -1.0, -1.0],
                camera_relative: false,
                dir_lights: vec![],
                point_lights,
            },
        }
    }

    fn sample_colormap(range: [f32; 2]) -> ColormapData {
        let mut bytes = Vec::with_capacity(256 * 4);
        for i in 0..256 {
            let t = i as f32 / 255.0;
            bytes.push((t * 255.0) as u8);
            bytes.push(((1.0 - (t - 0.5).abs() * 2.0).max(0.0) * 255.0) as u8);
            bytes.push(((1.0 - t) * 255.0) as u8);
            bytes.push(((0.1 + 0.9 * t) * 255.0) as u8);
        }
        ColormapData {
            name: None,
            rgba: TypedBuffer::from_u8(bytes),
            range,
            lowclip: [0.0, 0.0, 1.0, 0.0],
            highclip: [1.0, 1.0, 0.0, 1.0],
            nan_color: [0.0; 4],
            nearest: false,
        }
    }

    #[test]
    fn headless_volume_voxels_multilight_and_oit() {
        let mut hr = HeadlessRenderer::new().expect("headless wgpu init");

        // 1. Volume isosurface
        let mut graph = SceneGraph::default();
        graph.apply(ServerMessage::Hello {
            protocol_version: 1,
            title: "Volume".into(),
            size: [160, 160],
            px_per_unit: 1.0,
        });
        graph.apply(ServerMessage::UpsertScene {
            scene: make_3d_scene(vec![]),
        });
        let n = 16usize;
        let mut vol = Vec::with_capacity(n * n * n);
        for k in 0..n {
            for j in 0..n {
                for i in 0..n {
                    let x = (i as f32 / (n - 1) as f32) * 2.0 - 1.0;
                    let y = (j as f32 / (n - 1) as f32) * 2.0 - 1.0;
                    let z = (k as f32 / (n - 1) as f32) * 2.0 - 1.0;
                    vol.push((1.2 - (x * x + y * y + z * z).sqrt()).max(0.0));
                }
            }
        }
        graph.apply(ServerMessage::UpsertPlot {
            plot: PlotPayload {
                id: 10,
                scene_id: 1,
                z_order: 1,
                visible: true,
                inspectable: true,
                overdraw: false,
                transparency: false,
                depth_shift: 0.0,
                space: CoordSpace::Data,
                markerspace: CoordSpace::Data,
                model: Mat4::IDENTITY.to_cols_array(),
                world_normal_matrix: [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0],
                clip_planes: vec![],
                primitive: PrimitiveKind::Volume(VolumeData {
                    bounds_min: [-1.0, -1.0, -1.0],
                    bounds_max: [1.0, 1.0, 1.0],
                    dims: [n as u32, n as u32, n as u32],
                    data: TypedBuffer::from_f32(&vol),
                    algorithm: 0, // iso
                    colormap: sample_colormap([0.0, 1.2]),
                    isovalue: 0.45,
                    isorange: 0.12,
                    absorption: 1.0,
                    shading: true,
                    diffuse: [1.0, 1.0, 1.0],
                    specular: [0.3, 0.3, 0.3],
                    shininess: 32.0,
                    backlight: 0.0,
                    samples: 96,
                }),
                inspector: None,
            },
        });
        let vol_rgba = hr.render_rgba8(&mut graph, 160, 160).unwrap();
        let vol_non_bg = vol_rgba
            .chunks_exact(4)
            .filter(|px| px[0] < 245 || px[1] < 245 || px[2] < 245)
            .count();
        assert!(vol_non_bg > 500, "expected shaded volume isosurface pixels, got {vol_non_bg}");

        // 2. Voxels 3x3x3 with gap
        graph.apply(ServerMessage::RemovePlot { id: 10 });
        let mut chunk = vec![0u8; 27];
        chunk[1 + 3 + 9] = 1;
        chunk[0] = 2;
        graph.apply(ServerMessage::UpsertPlot {
            plot: PlotPayload {
                id: 11,
                scene_id: 1,
                z_order: 1,
                visible: true,
                inspectable: true,
                overdraw: false,
                transparency: false,
                depth_shift: 0.0,
                space: CoordSpace::Data,
                markerspace: CoordSpace::Data,
                model: Mat4::IDENTITY.to_cols_array(),
                world_normal_matrix: [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0],
                clip_planes: vec![],
                primitive: PrimitiveKind::Voxels(VoxelsData {
                    bounds_min: [-0.9, -0.9, -0.9],
                    bounds_max: [0.9, 0.9, 0.9],
                    dims: [3, 3, 3],
                    data: TypedBuffer::from_u8(chunk),
                    gap: 0.1,
                    palette_rgba: vec![
                        [0.0, 0.0, 0.0, 0.0],
                        [0.9, 0.2, 0.1, 1.0],
                        [0.1, 0.6, 0.9, 1.0],
                    ],
                    colormap: None,
                    shading: true,
                    diffuse: [1.0, 1.0, 1.0],
                    specular: [0.2, 0.2, 0.2],
                    shininess: 32.0,
                    backlight: 0.2,
                }),
                inspector: None,
            },
        });
        let vox_rgba = hr.render_rgba8(&mut graph, 160, 160).unwrap();
        let vox_non_bg = vox_rgba
            .chunks_exact(4)
            .filter(|px| px[0] < 240 || px[1] < 240 || px[2] < 240)
            .count();
        assert!(vox_non_bg > 200, "expected rendered voxel cube faces, got {vox_non_bg}");

        // 3. OIT + Multi-light overlapping translucent quads
        graph.apply(ServerMessage::RemovePlot { id: 11 });
        graph.apply(ServerMessage::UpsertScene {
            scene: make_3d_scene(vec![PointLightState {
                color: [1.0, 0.8, 0.2],
                position: [2.0, 0.0, 2.0],
                attenuation: [0.2, 0.0],
            }]),
        });
        graph.apply(ServerMessage::UpsertPlot {
            plot: PlotPayload {
                id: 12,
                scene_id: 1,
                z_order: 1,
                visible: true,
                inspectable: true,
                overdraw: false,
                transparency: true,
                depth_shift: 0.0,
                space: CoordSpace::Data,
                markerspace: CoordSpace::Data,
                model: Mat4::IDENTITY.to_cols_array(),
                world_normal_matrix: [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0],
                clip_planes: vec![],
                primitive: PrimitiveKind::Mesh(MeshData {
                    positions: TypedBuffer::from_f32(&[
                        -0.8, -0.8, 0.2, 0.8, -0.8, 0.2, 0.8, 0.8, 0.2, -0.8, 0.8, 0.2,
                    ]),
                    faces: TypedBuffer::from_u32(&[0, 1, 2, 0, 2, 3]),
                    normals: Some(TypedBuffer::from_f32(&[
                        0.0, 0.0, 1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 1.0,
                    ])),
                    uvs: None,
                    colors: ColorSource::Uniform {
                        rgba: [0.9, 0.1, 0.1, 0.5],
                    },
                    colormap: None,
                    uv_transform: [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0],
                    shading: true,
                    diffuse: [1.0, 1.0, 1.0],
                    specular: [0.2, 0.2, 0.2],
                    shininess: 16.0,
                    backlight: 0.5,
                    interpolate_in_fragment: false,
                }),
                inspector: None,
            },
        });
        graph.apply(ServerMessage::UpsertPlot {
            plot: PlotPayload {
                id: 13,
                scene_id: 1,
                z_order: 2,
                visible: true,
                inspectable: true,
                overdraw: false,
                transparency: true,
                depth_shift: 0.0,
                space: CoordSpace::Data,
                markerspace: CoordSpace::Data,
                model: Mat4::IDENTITY.to_cols_array(),
                world_normal_matrix: [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0],
                clip_planes: vec![],
                primitive: PrimitiveKind::Mesh(MeshData {
                    positions: TypedBuffer::from_f32(&[
                        -0.8, -0.8, -0.2, 0.8, -0.8, -0.2, 0.8, 0.8, -0.2, -0.8, 0.8, -0.2,
                    ]),
                    faces: TypedBuffer::from_u32(&[0, 1, 2, 0, 2, 3]),
                    normals: Some(TypedBuffer::from_f32(&[
                        0.0, 0.0, 1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 1.0,
                    ])),
                    uvs: None,
                    colors: ColorSource::Uniform {
                        rgba: [0.1, 0.1, 0.9, 0.5],
                    },
                    colormap: None,
                    uv_transform: [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0],
                    shading: true,
                    diffuse: [1.0, 1.0, 1.0],
                    specular: [0.2, 0.2, 0.2],
                    shininess: 16.0,
                    backlight: 0.5,
                    interpolate_in_fragment: false,
                }),
                inspector: None,
            },
        });
        let oit_rgba = hr.render_rgba8(&mut graph, 160, 160).unwrap();
        let purple_blended = oit_rgba
            .chunks_exact(4)
            .filter(|px| px[0] > 90 && px[2] > 90 && px[1] < px[0] && px[1] < px[2])
            .count();
        assert!(purple_blended > 200, "expected OIT red+blue overlap pixels, got {purple_blended}");
    }

    #[test]
    fn inset_block_background_occludes_parent_line_regardless_of_scene_id() {
        let mut hr = HeadlessRenderer::new().expect("adapter");
        let mut graph = SceneGraph::default();
        graph.apply(ServerMessage::Hello {
            protocol_version: 1,
            title: "Inset".into(),
            size: [160, 160],
            px_per_unit: 1.0,
        });
        let make_ortho = |id: u64, parent: Option<u64>, vp: [f32; 4], pv: [f32; 16]| SceneState {
            id,
            parent,
            viewport: vp,
            background: [1.0, 1.0, 1.0, 1.0],
            clear: parent.is_none(),
            visible: true,
            camera: CameraState {
                view: Mat4::IDENTITY.to_cols_array(),
                projection: pv,
                projectionview: pv,
                eyeposition: [0.0, 0.0, 1.0],
                resolution: [vp[2], vp[3]],
                is_3d: false,
                lookat: [0.0; 3],
                upvector: [0.0, 1.0, 0.0],
                fov: 45.0,
                near: -10.0,
                far: 10.0,
            },
            lights: LightState {
                ambient: [0.3; 3],
                dir_color: [0.8; 3],
                dir_direction: [1.0; 3],
                camera_relative: false,
                dir_lights: vec![],
                point_lights: vec![],
            },
        };
        let root_pv = makie_ortho(0.0, 160.0, 0.0, 160.0, -10_000.0, 10_000.0);
        let data_pv = makie_ortho(0.0, 10.0, 0.0, 10.0, -10_000.0, 10_000.0);
        // Root scene = 1000
        graph.apply(ServerMessage::UpsertScene {
            scene: make_ortho(1000, None, [0.0, 0.0, 160.0, 160.0], root_pv),
        });
        // Main axis block & data scene = 500 -> 501 (larger IDs than inset!)
        graph.apply(ServerMessage::UpsertScene {
            scene: make_ortho(500, Some(1000), [0.0, 0.0, 160.0, 160.0], root_pv),
        });
        graph.apply(ServerMessage::UpsertScene {
            scene: make_ortho(501, Some(500), [0.0, 0.0, 160.0, 160.0], data_pv),
        });
        // Inset axis block & data scene added later with smaller numeric IDs 10 -> 11
        graph.apply(ServerMessage::UpsertScene {
            scene: make_ortho(10, Some(1000), [0.0, 0.0, 160.0, 160.0], root_pv),
        });
        graph.apply(ServerMessage::UpsertScene {
            scene: make_ortho(11, Some(10), [80.0, 80.0, 70.0, 70.0], data_pv),
        });

        // Thick blue line across main axis (including center of inset at 115, 115 in bottom-left)
        graph.apply(ServerMessage::UpsertPlot {
            plot: PlotPayload {
                id: 1,
                scene_id: 501,
                z_order: 1,
                visible: true,
                inspectable: true,
                overdraw: false,
                transparency: false,
                depth_shift: 0.0,
                space: CoordSpace::Data,
                markerspace: CoordSpace::Pixel,
                model: Mat4::IDENTITY.to_cols_array(),
                world_normal_matrix: [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0],
                clip_planes: vec![],
                primitive: PrimitiveKind::Lines(LinesData {
                    is_segments: false,
                    positions: TypedBuffer::from_f32(&[0.0, 0.0, 0.0, 10.0, 10.0, 0.0]),
                    colors: ColorSource::Uniform {
                        rgba: [0.0, 0.0, 1.0, 1.0],
                    },
                    linewidth: ScalarOrBuffer::Scalar1(12.0),
                    linecap: 2,
                    joinstyle: 0,
                    miter_limit: 4.0,
                    pattern: None,
                    pattern_length: 1.0,
                    colormap: None,
                }),
                inspector: None,
            },
        });
        // Opaque white inset background mesh inside inset blockscene (10) at z = -100
        graph.apply(ServerMessage::UpsertPlot {
            plot: PlotPayload {
                id: 2,
                scene_id: 10,
                z_order: 2,
                visible: true,
                inspectable: false,
                overdraw: false,
                transparency: false,
                depth_shift: 0.0,
                space: CoordSpace::Pixel,
                markerspace: CoordSpace::Pixel,
                model: Mat4::IDENTITY.to_cols_array(),
                world_normal_matrix: [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0],
                clip_planes: vec![],
                primitive: PrimitiveKind::Mesh(MeshData {
                    positions: TypedBuffer::from_f32(&[
                        80.0, 80.0, -100.0, 150.0, 80.0, -100.0, 150.0, 150.0, -100.0, 80.0, 150.0, -100.0,
                    ]),
                    faces: TypedBuffer::from_u32(&[0, 1, 2, 0, 2, 3]),
                    normals: None,
                    uvs: None,
                    colors: ColorSource::Uniform {
                        rgba: [1.0, 1.0, 1.0, 1.0],
                    },
                    colormap: None,
                    uv_transform: [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0],
                    shading: false,
                    diffuse: [1.0; 3],
                    specular: [0.0; 3],
                    shininess: 1.0,
                    backlight: 0.0,
                    interpolate_in_fragment: false,
                }),
                inspector: None,
            },
        });
        // Red line inside inset data scene (11)
        graph.apply(ServerMessage::UpsertPlot {
            plot: PlotPayload {
                id: 3,
                scene_id: 11,
                z_order: 3,
                visible: true,
                inspectable: true,
                overdraw: false,
                transparency: false,
                depth_shift: 0.0,
                space: CoordSpace::Data,
                markerspace: CoordSpace::Pixel,
                model: Mat4::IDENTITY.to_cols_array(),
                world_normal_matrix: [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0],
                clip_planes: vec![],
                primitive: PrimitiveKind::Lines(LinesData {
                    is_segments: false,
                    positions: TypedBuffer::from_f32(&[0.0, 5.0, 0.0, 10.0, 5.0, 0.0]),
                    colors: ColorSource::Uniform {
                        rgba: [1.0, 0.0, 0.0, 1.0],
                    },
                    linewidth: ScalarOrBuffer::Scalar1(8.0),
                    linecap: 2,
                    joinstyle: 0,
                    miter_limit: 4.0,
                    pattern: None,
                    pattern_length: 1.0,
                    colormap: None,
                }),
                inspector: None,
            },
        });

        let rgba = hr.render_rgba8(&mut graph, 160, 160).unwrap();
        // Outside the inset at (40,40), the main diagonal blue line is visible.
        let blue_y = 160usize - 1 - 40;
        let bidx = (blue_y * 160 + 40) * 4;
        assert!(
            rgba[bidx + 2] > 200 && rgba[bidx] < 50,
            "expected main blue diagonal at (40,40), got {:?}",
            &rgba[bidx..bidx + 4]
        );
        // Inside the inset along the main diagonal path at (95,95) (below red line),
        // the white inset background must occlude the parent blue diagonal line underneath.
        let top_y = 160usize - 1 - 95;
        let idx = (top_y * 160 + 95) * 4;
        assert!(
            rgba[idx] > 240 && rgba[idx + 1] > 240 && rgba[idx + 2] > 240,
            "expected white inset background at (95,95), got {:?}",
            &rgba[idx..idx + 4]
        );
        // Center of inset red horizontal line (x=115, bottom-up y=115 -> top-down y=45) must be red.
        let red_y = 160usize - 1 - 115;
        let ridx = (red_y * 160 + 115) * 4;
        assert!(
            rgba[ridx] > 200 && rgba[ridx + 2] < 50,
            "expected red inset line over white background at (115,115), got {:?}",
            &rgba[ridx..ridx + 4]
        );
    }

    #[test]
    fn thick_polyline_joins_fill_outer_corners() {
        let mut hr = HeadlessRenderer::new().expect("adapter");
        let mut graph = SceneGraph::default();
        graph.apply(ServerMessage::Hello {
            protocol_version: 1,
            title: "Joins".into(),
            size: [160, 160],
            px_per_unit: 1.0,
        });
        let pv = makie_ortho(0.0, 10.0, 0.0, 10.0, -10_000.0, 10_000.0);
        graph.apply(ServerMessage::UpsertScene {
            scene: SceneState {
                id: 1,
                parent: None,
                viewport: [0.0, 0.0, 160.0, 160.0],
                background: [1.0, 1.0, 1.0, 1.0],
                clear: true,
                visible: true,
                camera: CameraState {
                    view: Mat4::IDENTITY.to_cols_array(),
                    projection: pv,
                    projectionview: pv,
                    eyeposition: [0.0, 0.0, 1.0],
                    resolution: [160.0, 160.0],
                    is_3d: false,
                    lookat: [0.0; 3],
                    upvector: [0.0, 1.0, 0.0],
                    fov: 45.0,
                    near: -10.0,
                    far: 10.0,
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
        graph.apply(ServerMessage::UpsertPlot {
            plot: PlotPayload {
                id: 1,
                scene_id: 1,
                z_order: 1,
                visible: true,
                inspectable: true,
                overdraw: false,
                transparency: false,
                depth_shift: 0.0,
                space: CoordSpace::Data,
                markerspace: CoordSpace::Pixel,
                model: Mat4::IDENTITY.to_cols_array(),
                world_normal_matrix: [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0],
                clip_planes: vec![],
                primitive: PrimitiveKind::Lines(LinesData {
                    is_segments: false,
                    positions: TypedBuffer::from_f32(&[2.0, 2.0, 0.0, 5.0, 8.0, 0.0, 8.0, 2.0, 0.0]),
                    colors: ColorSource::Uniform {
                        rgba: [0.0, 0.0, 0.0, 1.0],
                    },
                    linewidth: ScalarOrBuffer::Scalar1(30.0),
                    linecap: 0,
                    joinstyle: 2,
                    miter_limit: 4.0,
                    pattern: None,
                    pattern_length: 1.0,
                    colormap: None,
                }),
                inspector: None,
            },
        });
        let rgba = hr.render_rgba8(&mut graph, 160, 160).unwrap();
        // Peak vertex (5, 8) maps to (80, 128) bottom-up; outer corner at y = 136 is 8 px above
        // the peak (within halfwidth = 15 px) and would be white if butt ends left a wedge gap.
        let top_y = 160usize - 1 - 136;
        let idx = (top_y * 160 + 80) * 4;
        assert!(
            rgba[idx] < 50 && rgba[idx + 1] < 50 && rgba[idx + 2] < 50,
            "expected round-joined black pixels above peak vertex at (80,136), got {:?}",
            &rgba[idx..idx + 4]
        );
    }

    #[test]
    fn msaa_smooths_slanted_mesh_edges() {
        let mut hr = HeadlessRenderer::new().expect("headless wgpu init");
        let mut graph = SceneGraph::default();
        graph.apply(ServerMessage::Hello {
            protocol_version: 1,
            title: "MSAA Mesh".into(),
            size: [160, 160],
            px_per_unit: 1.0,
        });
        graph.apply(ServerMessage::UpsertScene {
            scene: make_2d_scene(),
        });
        graph.apply(ServerMessage::UpsertPlot {
            plot: PlotPayload {
                id: 1,
                scene_id: 1,
                z_order: 1,
                visible: true,
                inspectable: true,
                overdraw: false,
                transparency: false,
                depth_shift: 0.0,
                space: CoordSpace::Data,
                markerspace: CoordSpace::Pixel,
                model: Mat4::IDENTITY.to_cols_array(),
                world_normal_matrix: [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0],
                clip_planes: vec![],
                primitive: PrimitiveKind::Mesh(MeshData {
                    positions: TypedBuffer::from_f32(&[
                        1.0, 1.0, 0.0,
                        9.0, 3.0, 0.0,
                        4.0, 9.0, 0.0,
                    ]),
                    faces: TypedBuffer::from_u32(&[0, 1, 2]),
                    normals: None,
                    uvs: None,
                    colors: ColorSource::Uniform {
                        rgba: [0.0, 0.0, 0.0, 1.0],
                    },
                    colormap: None,
                    uv_transform: [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0],
                    shading: false,
                    diffuse: [1.0; 3],
                    specular: [0.0; 3],
                    shininess: 32.0,
                    backlight: 0.0,
                    interpolate_in_fragment: false,
                }),
                inspector: None,
            },
        });
        let rgba = hr.render_rgba8(&mut graph, 160, 160).unwrap();
        let intermediate_gray = rgba
            .chunks_exact(4)
            .filter(|px| px[0] > 20 && px[0] < 235 && px[1] > 20 && px[1] < 235)
            .count();
        assert!(
            intermediate_gray >= 20,
            "expected MSAA intermediate gray edge pixels along slanted mesh boundary, got {intermediate_gray}"
        );
    }

    #[test]
    fn headless_render_ignores_trailing_hidden_and_empty_scene_groups() {
        let mut hr = HeadlessRenderer::new().expect("headless wgpu init");
        let mut graph = SceneGraph::default();
        graph.apply(ServerMessage::Hello {
            protocol_version: 1,
            title: "Trailing Empty".into(),
            size: [200, 200],
            px_per_unit: 1.0,
        });
        graph.apply(ServerMessage::UpsertScene {
            scene: make_2d_scene(),
        });
        let identity = Mat4::IDENTITY.to_cols_array();
        let nm = [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0];
        graph.apply(ServerMessage::UpsertPlot {
            plot: PlotPayload {
                id: 10,
                scene_id: 1,
                z_order: 1,
                visible: true,
                inspectable: true,
                overdraw: false,
                transparency: false,
                depth_shift: 0.0,
                space: CoordSpace::Data,
                markerspace: CoordSpace::Pixel,
                model: identity,
                world_normal_matrix: nm,
                clip_planes: vec![],
                primitive: PrimitiveKind::Lines(LinesData {
                    is_segments: false,
                    positions: TypedBuffer::from_f32(&[1.0, 1.0, 0.0, 9.0, 9.0, 0.0]),
                    colors: ColorSource::Uniform {
                        rgba: [0.0, 0.0, 1.0, 1.0],
                    },
                    linewidth: ScalarOrBuffer::Scalar1(4.0),
                    linecap: 2,
                    joinstyle: 0,
                    miter_limit: 4.0,
                    pattern: None,
                    pattern_length: 1.0,
                    colormap: None,
                }),
                inspector: None,
            },
        });

        // Trailing hidden scene (simulating a detached Axis whose plots belong to it)
        let mut hidden_scene = make_2d_scene();
        hidden_scene.id = 2;
        hidden_scene.visible = false;
        graph.apply(ServerMessage::UpsertScene { scene: hidden_scene });
        graph.apply(ServerMessage::UpsertPlot {
            plot: PlotPayload {
                id: 20,
                scene_id: 2,
                z_order: 2,
                visible: true,
                inspectable: true,
                overdraw: false,
                transparency: false,
                depth_shift: 0.0,
                space: CoordSpace::Data,
                markerspace: CoordSpace::Pixel,
                model: identity,
                world_normal_matrix: nm,
                clip_planes: vec![],
                primitive: PrimitiveKind::Lines(LinesData {
                    is_segments: false,
                    positions: TypedBuffer::from_f32(&[1.0, 9.0, 0.0, 9.0, 1.0, 0.0]),
                    colors: ColorSource::Uniform {
                        rgba: [1.0, 0.0, 0.0, 1.0],
                    },
                    linewidth: ScalarOrBuffer::Scalar1(4.0),
                    linecap: 2,
                    joinstyle: 0,
                    miter_limit: 4.0,
                    pattern: None,
                    pattern_length: 1.0,
                    colormap: None,
                }),
                inspector: None,
            },
        });

        // Trailing visible scene with zero plots
        let mut empty_scene = make_2d_scene();
        empty_scene.id = 3;
        empty_scene.visible = true;
        graph.apply(ServerMessage::UpsertScene { scene: empty_scene });

        let rgba = hr.render_rgba8(&mut graph, 200, 200).unwrap();
        let blue_pixels = rgba
            .chunks_exact(4)
            .filter(|px| px[2] > 200 && px[0] < 50 && px[1] < 50)
            .count();
        let magenta_pixels = rgba
            .chunks_exact(4)
            .filter(|px| px[0] > 200 && px[1] < 50 && px[2] > 200)
            .count();
        assert!(blue_pixels > 50, "expected blue line pixels, got {blue_pixels}");
        assert_eq!(magenta_pixels, 0, "expected zero uninitialized magenta pixels");
    }
}
