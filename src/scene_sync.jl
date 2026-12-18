# Reactive Scene, Axis, and Plot synchronization from Julia to the Rust viewer.

function _extract_scene_state(scene::Scene, parent_id::Union{Nothing, UInt64})
    sid = UInt64(objectid(scene))
    area = Makie.viewport(scene)[]
    orig = minimum(area)
    w = widths(area)
    cam = scene.camera
    cc = Makie.cameracontrols(scene)
    is_3d = cc isa Makie.Camera3D
    lookat = is_3d ? Float32[cc.lookat[]...] : Float32[0.0f0, 0.0f0, 0.0f0]
    upvec = is_3d ? Float32[cc.upvector[]...] : Float32[0.0f0, 1.0f0, 0.0f0]
    fov = is_3d ? Float32(cc.fov[]) : 45.0f0
    near = is_3d ? Float32(cc.near[]) : 0.1f0
    far = is_3d ? Float32(cc.far[]) : 100.0f0

    bg = Makie.to_color(scene.backgroundcolor[])
    amb = haskey(scene.compute, :ambient_color) ? scene.compute[:ambient_color][] : RGBf(0.3, 0.3, 0.3)
    dcol = haskey(scene.compute, :dirlight_color) ? scene.compute[:dirlight_color][] : RGBf(0.8, 0.8, 0.8)
    ddir = haskey(scene.compute, :dirlight_direction) ? scene.compute[:dirlight_direction][] : Vec3f(1, 1, 1)
    cam_rel = haskey(scene.compute, :dirlight_cam_relative) ? Bool(scene.compute[:dirlight_cam_relative][]) : false

    dir_lights = Dict{String, Any}[]
    point_lights = Dict{String, Any}[]
    raw_lights = if isdefined(Makie, :get_lights)
        try
            Makie.get_lights(scene)
        catch
            Any[]
        end
    else
        Any[]
    end
    for l in raw_lights
        if l isa Makie.DirectionalLight
            push!(dir_lights, Dict{String, Any}(
                "color" => pack_rgb(l.color),
                "direction" => pack_vec3(l.direction),
                "camera_relative" => Bool(l.camera_relative),
            ))
        elseif l isa Makie.PointLight
            push!(point_lights, Dict{String, Any}(
                "color" => pack_rgb(l.color),
                "position" => pack_vec3(l.position),
                "attenuation" => Float32[Float32(l.attenuation[1]), Float32(l.attenuation[2])],
            ))
        elseif l isa Makie.SpotLight
            push!(point_lights, Dict{String, Any}(
                "color" => pack_rgb(l.color),
                "position" => pack_vec3(l.position),
                "attenuation" => Float32[1.0f0, 0.0f0],
            ))
        end
    end

    return Dict{String, Any}(
        "id" => sid,
        "parent" => parent_id,
        "viewport" => Float32[Float32(orig[1]), Float32(orig[2]), Float32(w[1]), Float32(w[2])],
        "background" => pack_rgba(bg),
        "clear" => Bool(Makie.to_value(scene.clear)),
        "visible" => Bool(Makie.to_value(scene.visible)),
        "camera" => Dict{String, Any}(
            "view" => pack_mat4(cam.view[]),
            "projection" => pack_mat4(cam.projection[]),
            "projectionview" => pack_mat4(cam.projectionview[]),
            "eyeposition" => pack_vec3(cam.eyeposition[]),
            "resolution" => pack_vec2(cam.resolution[]),
            "is_3d" => is_3d,
            "lookat" => lookat,
            "upvector" => upvec,
            "fov" => fov,
            "near" => near,
            "far" => far,
        ),
        "lights" => Dict{String, Any}(
            "ambient" => pack_rgb(amb),
            "dir_color" => pack_rgb(dcol),
            "dir_direction" => pack_vec3(ddir),
            "camera_relative" => cam_rel,
            "dir_lights" => dir_lights,
            "point_lights" => point_lights,
        ),
    )
end

function _expand_auto_limits(lo_raw::Float64, hi_raw::Float64, scale, margins)::Tuple{Float64, Float64}
    lo_t = Float64(scale(lo_raw))
    hi_t = Float64(scale(hi_raw))
    if !isfinite(lo_t) || !isfinite(hi_t)
        return (lo_raw, hi_raw)
    end
    span = hi_t - lo_t
    if span <= 0.0
        lo_t -= 0.5
        hi_t += 0.5
    else
        lo_t -= span * Float64(margins[1])
        hi_t += span * Float64(margins[2])
    end
    inv_scale = Makie.inverse_transform(scale)
    out_lo = Float64(inv_scale(lo_t))
    out_hi = Float64(inv_scale(hi_t))
    return (isfinite(out_lo) && isfinite(out_hi)) ? (out_lo, out_hi) : (lo_raw, hi_raw)
end

function _axis_dim_reset_limits(ax::Makie.Axis, dim::Int, fb_lo::Float64, fb_hi::Float64)::Tuple{Float64, Float64}
    rlims = ax.limits[]
    spec = if rlims isa Tuple && length(rlims) == 4
        (rlims[2 * (dim - 1) + 1], rlims[2 * (dim - 1) + 2])
    elseif rlims isa Tuple && length(rlims) == 2
        v = rlims[dim]
        v isa Tuple && length(v) == 2 ? (v[1], v[2]) : (nothing, nothing)
    else
        (nothing, nothing)
    end

    explicit_lo = spec[1] isa Real ? Float64(spec[1]) : nothing
    explicit_hi = spec[2] isa Real ? Float64(spec[2]) : nothing
    if !isnothing(explicit_lo) && !isnothing(explicit_hi)
        return (explicit_lo, explicit_hi)
    end

    auto_bounds = try
        Makie.getlimits(ax, dim)
    catch
        nothing
    end
    auto_lo, auto_hi = if auto_bounds isa Tuple && length(auto_bounds) == 2 &&
                          isfinite(auto_bounds[1]) && isfinite(auto_bounds[2])
        scale = dim == 1 ? ax.xscale[] : ax.yscale[]
        margins = dim == 1 ? ax.xautolimitmargin[] : ax.yautolimitmargin[]
        _expand_auto_limits(Float64(auto_bounds[1]), Float64(auto_bounds[2]), scale, margins)
    else
        (fb_lo, fb_hi)
    end
    return (
        isnothing(explicit_lo) ? auto_lo : explicit_lo,
        isnothing(explicit_hi) ? auto_hi : explicit_hi,
    )
end

# Stands in for a zoom, pan or reset interaction of Makie, which the viewer does instead. Makie has
# no method for it, so it does nothing. With both, a legend that takes the release of the mouse
# leaves Makie in a drag, which draws a second zoom rectangle. The axis keeps whether the
# interaction is active, which the viewer follows.
struct ViewerInteraction end

function _replace_interactions!(ax::Makie.Axis)
    for (name, (active, interaction)) in ax.interactions
        if interaction isa Union{Makie.RectangleZoom, Makie.ScrollZoom, Makie.DragPan, Makie.LimitReset}
            ax.interactions[name] = (active, ViewerInteraction())
        end
    end
    return nothing
end

# What the mouse can change on the axis, in x and y.
# TODO: `zoombutton`, and the keys that limit a zoom or a pan to one direction or reset the limits.
function _extract_axis_interactions(ax::Makie.Axis)
    function active(name)
        on, interaction = get(ax.interactions, name, (false, nothing))
        return on && interaction isa ViewerInteraction
    end
    return Dict{String, Any}(
        "rectangle_zoom" => Bool[active(:rectanglezoom) && ax.xrectzoom[], active(:rectanglezoom) && ax.yrectzoom[]],
        "scroll_zoom" => Bool[active(:scrollzoom) && !ax.xzoomlock[], active(:scrollzoom) && !ax.yzoomlock[]],
        "pan" => Bool[active(:dragpan) && !ax.xpanlock[], active(:dragpan) && !ax.ypanlock[]],
        "pan_button" => Int(ax.panbutton[]),
        "reset" => active(:limitreset),
    )
end

function _extract_axis_meta(ax::Makie.Axis)
    aid = UInt64(objectid(ax))
    rescaling = ax.scene.float32convert.scaling[]
    lims = ax.finallimits[]
    mn = minimum(lims)
    mx = maximum(lims)
    rx0, rx1 = _axis_dim_reset_limits(ax, 1, Float64(mn[1]), Float64(mx[1]))
    ry0, ry1 = _axis_dim_reset_limits(ax, 2, Float64(mn[2]), Float64(mx[2]))
    prot = ax.layoutobservables.protrusions[]
    linked_x = UInt64[UInt64(objectid(a)) for a in ax.xaxislinks]
    linked_y = UInt64[UInt64(objectid(a)) for a in ax.yaxislinks]

    return Dict{String, Any}(
        "axis_id" => aid,
        "data_scene_id" => UInt64(objectid(ax.scene)),
        "block_scene_id" => UInt64(objectid(ax.blockscene)),
        "limits" => Float64[mn[1], mn[2], mx[1], mx[2]],
        "reset_limits" => Float64[rx0, ry0, rx1, ry1],
        "xscale" => pack_axis_scale(ax.xscale[]),
        "yscale" => pack_axis_scale(ax.yscale[]),
        "xreversed" => Bool(ax.xreversed[]),
        "yreversed" => Bool(ax.yreversed[]),
        "rescaling" => Dict{String, Any}(
            "scale" => Float64[rescaling.scale[1], rescaling.scale[2]],
            "offset" => Float64[rescaling.offset[1], rescaling.offset[2]],
        ),
        "protrusions" => Float32[Float32(prot.left), Float32(prot.right), Float32(prot.bottom), Float32(prot.top)],
        "xaxis_top" => (ax.xaxisposition[] === :top),
        "yaxis_right" => (ax.yaxisposition[] === :right),
        "linked_x" => linked_x,
        "linked_y" => linked_y,
        "makie_tick_plot_ids" => UInt64[],
        "custom_xticks" => (ax.xticks[] !== Makie.automatic),
        "custom_yticks" => (ax.yticks[] !== Makie.automatic),
        "xlabel" => string(ax.xlabel[]),
        "ylabel" => string(ax.ylabel[]),
        "title" => string(ax.title[]),
        "decorations" => Dict{String, Any}(
            "xgridvisible" => Bool(ax.xgridvisible[]),
            "ygridvisible" => Bool(ax.ygridvisible[]),
            "xminorgridvisible" => Bool(ax.xminorgridvisible[]),
            "yminorgridvisible" => Bool(ax.yminorgridvisible[]),
            "xticksvisible" => Bool(ax.xticksvisible[]),
            "yticksvisible" => Bool(ax.yticksvisible[]),
            "xminorticksvisible" => Bool(ax.xminorticksvisible[]),
            "yminorticksvisible" => Bool(ax.yminorticksvisible[]),
            "topspinevisible" => Bool(ax.topspinevisible[]),
            "rightspinevisible" => Bool(ax.rightspinevisible[]),
            "bottomspinevisible" => Bool(ax.bottomspinevisible[]),
            "leftspinevisible" => Bool(ax.leftspinevisible[]),
        ),
        "interactions" => _extract_axis_interactions(ax),
    )
end

function _schedule_flush!(screen)
    (!screen.config.visible || !screen.open || screen.defer_flush[]) && return nothing
    if !Threads.atomic_cas!(screen.flush_scheduled, false, true)
        @async begin
            yield()
            screen.flush_scheduled[] = false
            try
                screen.open && !screen.defer_flush[] && flush_updates!(screen)
            catch e
                @warn "Scheduled flush failed" exception = (e, catch_backtrace())
            end
        end
    end
    return nothing
end

struct _PlotDirtyHook
    screen::Any
    scene::Scene
    plot::AbstractPlot
end
function (h::_PlotDirtyHook)(_)
    @lock h.screen.sync_lock push!(h.screen.dirty_plots, (h.scene, h.plot))
    _schedule_flush!(h.screen)
    return nothing
end

struct _SceneDirtyHook
    screen::Any
    scene::Scene
    parent_id::Union{Nothing, UInt64}
    force::Bool
end
function (h::_SceneDirtyHook)(_)
    _mark_scene_dirty!(h.screen, h.scene, h.parent_id; force = h.force)
    return nothing
end

struct _AxisDirtyHook
    screen::Any
    axis::Makie.Axis
end
function (h::_AxisDirtyHook)(_)
    h.screen.syncing_from_viewer[] && return nothing
    @lock h.screen.sync_lock push!(h.screen.dirty_axes, h.axis)
    _schedule_flush!(h.screen)
    return nothing
end

function _register_plot_observers!(screen, scene::Scene, plot::AbstractPlot)
    if plot isa Makie.ComputePlots
        pid = UInt64(objectid(plot))
        screen.id_to_plot[pid] = plot
        if !haskey(screen.plot_observers, pid)
            obs_fn = on(_PlotDirtyHook(screen, scene, plot), plot.attributes.onchange)
            screen.plot_observers[pid] = (plot, obs_fn)
        end
    end
    for child in plot.plots
        _register_plot_observers!(screen, scene, child)
    end
    return nothing
end

function _collect_scene_plots!(screen, scene::Scene, plots::Vector{Plot}, msgs::Vector{Dict{String, Any}}, z_counter::Ref{Int32}, parent_inspectable::Bool = true)
    sid = UInt64(objectid(scene))
    for plot in plots
        eff_inspectable = parent_inspectable && (!haskey(plot, :inspectable) || Bool(plot.inspectable[]))
        if plot isa Makie.ComputePlots
            pid = UInt64(objectid(plot))
            screen.id_to_plot[pid] = plot
            screen.plot_effective_inspectable[pid] = eff_inspectable
            z_counter[] += Int32(1)
            z = z_counter[]
            screen.plot_zorder[pid] = z
            msg, extras = _build_plot_payload(screen, scene, plot, pid, sid, z; inspectable_override = eff_inspectable)
            append!(msgs, extras)
            !isnothing(msg) && push!(msgs, msg)
            _register_plot_observers!(screen, scene, plot)
        end
        if !isempty(plot.plots)
            _collect_scene_plots!(screen, scene, plot.plots, msgs, z_counter, eff_inspectable)
        end
    end
    return nothing
end

function _register_scene_observers!(screen, scene::Scene, parent_id::Union{Nothing, UInt64})
    sid = UInt64(objectid(scene))
    screen.id_to_scene[sid] = scene
    haskey(screen.scene_observers, sid) && return nothing

    obs_list = Any[
        on(_SceneDirtyHook(screen, scene, parent_id, true), Makie.viewport(scene)),
        on(_SceneDirtyHook(screen, scene, parent_id, true), scene.backgroundcolor),
        on(_SceneDirtyHook(screen, scene, parent_id, true), scene.visible),
        on(_SceneDirtyHook(screen, scene, parent_id, false), scene.camera.projectionview),
        on(_SceneDirtyHook(screen, scene, parent_id, false), scene.camera.eyeposition),
        on(_SceneDirtyHook(screen, scene, parent_id, false), scene.compute.onchange),
    ]
    screen.scene_observers[sid] = obs_list
    return nothing
end

function _mark_scene_dirty!(screen, scene::Scene, parent_id::Union{Nothing, UInt64}; force::Bool = false)
    !force && screen.syncing_from_viewer[] && return
    @lock screen.sync_lock push!(screen.dirty_scenes, scene)
    _schedule_flush!(screen)
    return
end

function _collect_subtree_msgs!(screen, scene::Scene, parent_id::Union{Nothing, UInt64}, msgs::Vector{Dict{String, Any}}, z_counter::Ref{Int32} = Ref(Int32(0)))
    sid = UInt64(objectid(scene))
    screen.id_to_scene[sid] = scene
    _register_scene_observers!(screen, scene, parent_id)

    push!(msgs, Dict{String, Any}(
        "op" => "upsert_scene",
        "scene" => _extract_scene_state(scene, parent_id),
    ))
    _collect_scene_plots!(screen, scene, scene.plots, msgs, z_counter)

    for child in scene.children
        _collect_subtree_msgs!(screen, child, sid, msgs, z_counter)
    end
    return nothing
end

function _sync_subtree!(screen, scene::Scene, parent_id::Union{Nothing, UInt64}, z_counter::Ref{Int32} = Ref(Int32(0)))
    msgs = Dict{String, Any}[]
    _collect_subtree_msgs!(screen, scene, parent_id, msgs, z_counter)

    if !isempty(msgs) && !isnothing(screen.viewer) && screen.open
        _send_batch!(screen, msgs)
    end
    return nothing
end

# Send `msgs`, which can draw or remove plots, and then note the points that the viewer has.
function _send_batch!(screen, msgs)
    @lock FIGURE_LOCK begin
        send_msg!(screen.viewer, Dict{String, Any}("op" => "batch", "messages" => msgs))
        for msg in msgs
            if msg["op"] == "remove_plot"
                delete!(screen.sent_points, msg["id"])
            elseif msg["op"] == "upsert_plot" && msg["plot"]["primitive"]["kind"] in ("lines", "scatter")
                screen.sent_points[msg["plot"]["id"]] = get(msg["plot"]["primitive"]["positions"], "id", UInt64(0))
            end
        end
    end
    return nothing
end

# Make `screen` follow `ax`: the viewer zooms and pans it in place of Makie, and a change of its
# limits or of its zoom and pan settings goes to the viewer. An axis made after the figure is
# displayed, as `hist(fig[1, 1], data)` in the REPL, comes here too.
function _track_axis!(screen, ax::Makie.Axis)
    aid = UInt64(objectid(ax))
    screen.id_to_axis[aid] = ax
    _replace_interactions!(ax)
    if !haskey(screen.axis_observers, aid)
        settings = (ax.xrectzoom, ax.yrectzoom, ax.xzoomlock, ax.yzoomlock, ax.xpanlock, ax.ypanlock, ax.panbutton)
        screen.axis_observers[aid] = [on(_AxisDirtyHook(screen, ax), o) for o in (ax.finallimits, settings...)]
    end
    return nothing
end

# Send the axes of the figure that the viewer does not have yet, and the layout. An axis made after
# the figure was displayed, as by `hist(fig[1, 1], data)` in the REPL, joins the figure only after
# the plots of its decorations reach the screen, so the first plot drawn in it sends it.
function _sync_new_axes!(screen)
    figure = screen.figure
    isnothing(figure) && return nothing
    any(blk -> blk isa Makie.Axis && !haskey(screen.id_to_axis, UInt64(objectid(blk))), figure.content) || return nothing
    msgs = Dict{String, Any}[]
    _collect_figure_axes_msgs!(screen, figure, msgs)
    _collect_layout_meta_msg!(screen, figure, msgs)
    _send_batch!(screen, msgs)
    return nothing
end

function _collect_figure_axes_msgs!(
    screen,
    figure::Union{Nothing, Makie.Figure},
    msgs::Vector{Dict{String, Any}},
    emitted_axes::Union{Nothing, Set{UInt64}} = nothing,
)
    isnothing(figure) && return nothing
    live_axes = Set{UInt64}()
    for blk in figure.content
        if blk isa Makie.Axis
            aid = UInt64(objectid(blk))
            push!(live_axes, aid)
            _track_axis!(screen, blk)
            push!(msgs, Dict{String, Any}(
                "op" => "upsert_axis_meta",
                "axis" => _extract_axis_meta(blk),
            ))
            !isnothing(emitted_axes) && push!(emitted_axes, aid)
        elseif blk isa Makie.Axis3
            aid = UInt64(objectid(blk))
            screen.id_to_axis3[aid] = blk
            get!(screen.axis3_initial, aid) do
                (Float64(blk.elevation[]), Float64(blk.azimuth[]), Float64(blk.zoom_mult[]))
            end
        end
    end
    for aid in collect(keys(screen.id_to_axis))
        if !(aid in live_axes)
            pop!(screen.id_to_axis, aid, nothing)
            o = pop!(screen.axis_observers, aid, nothing)
            if !isnothing(o)
                foreach(Observables.off, o)
            end
        end
    end
    return nothing
end

function _collect_layout_meta_msg!(
    screen,
    figure::Union{Nothing, Makie.Figure},
    msgs::Vector{Dict{String, Any}},
)
    isnothing(figure) && return nothing
    push!(msgs, Dict{String, Any}(
        "op" => "upsert_layout_meta",
        "layout" => _extract_layout_meta(screen, figure),
    ))
    return nothing
end

function _walk_live_plots!(
    screen,
    scene::Scene,
    plots::Vector{Plot},
    live_plots::Set{UInt64},
    msgs::Vector{Dict{String, Any}},
    emitted_plots::Set{UInt64},
    z_counter::Ref{Int32},
    parent_inspectable::Bool = true,
)
    sid = UInt64(objectid(scene))
    for plot in plots
        eff_inspectable = parent_inspectable && (!haskey(plot, :inspectable) || Bool(plot.inspectable[]))
        if plot isa Makie.ComputePlots
            pid = UInt64(objectid(plot))
            push!(live_plots, pid)
            z_counter[] += Int32(1)
            z = z_counter[]
            is_new = !haskey(screen.id_to_plot, pid)
            screen.id_to_plot[pid] = plot
            screen.plot_effective_inspectable[pid] = eff_inspectable
            screen.plot_zorder[pid] = z
            if is_new
                msg, extras = _build_plot_payload(screen, scene, plot, pid, sid, z; inspectable_override = eff_inspectable)
                append!(msgs, extras)
                !isnothing(msg) && push!(msgs, msg)
                _register_plot_observers!(screen, scene, plot)
                push!(emitted_plots, pid)
            end
        end
        if !isempty(plot.plots)
            _walk_live_plots!(screen, scene, plot.plots, live_plots, msgs, emitted_plots, z_counter, eff_inspectable)
        end
    end
    return nothing
end

function _walk_live_scenes!(
    screen,
    scene::Scene,
    parent_id::Union{Nothing, UInt64},
    live_scenes::Set{UInt64},
    live_plots::Set{UInt64},
    msgs::Vector{Dict{String, Any}},
    emitted_scenes::Set{UInt64},
    emitted_plots::Set{UInt64},
    z_counter::Ref{Int32},
)
    sid = UInt64(objectid(scene))
    push!(live_scenes, sid)
    is_new = !haskey(screen.id_to_scene, sid)
    screen.id_to_scene[sid] = scene
    if is_new
        _register_scene_observers!(screen, scene, parent_id)
        push!(msgs, Dict{String, Any}(
            "op" => "upsert_scene",
            "scene" => _extract_scene_state(scene, parent_id),
        ))
        push!(emitted_scenes, sid)
    end
    _walk_live_plots!(screen, scene, scene.plots, live_plots, msgs, emitted_plots, z_counter)
    for child in scene.children
        _walk_live_scenes!(screen, child, sid, live_scenes, live_plots, msgs, emitted_scenes, emitted_plots, z_counter)
    end
    return nothing
end

function _reconcile_live_tree!(
    screen,
    msgs::Vector{Dict{String, Any}},
    emitted_plots::Set{UInt64},
    emitted_scenes::Set{UInt64},
)
    isnothing(screen.scene) && return nothing
    live_scenes = Set{UInt64}()
    live_plots = Set{UInt64}()
    _walk_live_scenes!(screen, screen.scene, nothing, live_scenes, live_plots, msgs, emitted_scenes, emitted_plots, Ref(Int32(0)))

    for pid in collect(keys(screen.id_to_plot))
        if !(pid in live_plots)
            pop!(screen.id_to_plot, pid, nothing)
            pop!(screen.plot_zorder, pid, nothing)
            pop!(screen.plot_effective_inspectable, pid, nothing)
            obs_pair = pop!(screen.plot_observers, pid, nothing)
            if !isnothing(obs_pair)
                try
                    Observables.off(obs_pair[2])
                catch
                end
            end
            push!(msgs, Dict{String, Any}("op" => "remove_plot", "id" => pid))
        end
    end

    for sid in collect(keys(screen.id_to_scene))
        if !(sid in live_scenes)
            pop!(screen.id_to_scene, sid, nothing)
            obs_list = pop!(screen.scene_observers, sid, nothing)
            if !isnothing(obs_list)
                for o in obs_list
                    try
                        Observables.off(o)
                    catch
                    end
                end
            end
            push!(msgs, Dict{String, Any}("op" => "remove_scene", "id" => sid))
        end
    end
    return nothing
end

function _collect_flush_msgs!(
    screen;
    ack_seq::UInt64 = UInt64(0),
    include_layout::Bool = false,
    include_axes::Bool = false,
    update_layout::Bool = true,
    reconcile_tree::Bool = (include_axes || include_layout),
)::Vector{Dict{String, Any}}
    isnothing(screen.scene) && return Dict{String, Any}[]
    @lock FIGURE_LOCK begin
        prev_defer = screen.defer_flush[]
        screen.defer_flush[] = true
        try
            msgs = Dict{String, Any}[]
            emitted_plots = Set{UInt64}()
            emitted_scenes = Set{UInt64}()
            emitted_axes = Set{UInt64}()

            if ack_seq > 0
                push!(msgs, Dict{String, Any}("op" => "ack_interaction", "seq" => ack_seq))
            end

            if screen.tree_dirty[] || reconcile_tree
                screen.tree_dirty[] = false
                _reconcile_live_tree!(screen, msgs, emitted_plots, emitted_scenes)
            end

            # Ensure lazy ComputePipeline outputs are resolved so `onchange` fires before draining
            for (pid, plot) in collect(screen.id_to_plot)
                (pid in emitted_plots) && continue
                if plot isa Makie.ComputePlots
                    sc = Makie.parent_scene(plot)
                    sc === nothing && continue
                    for key in (:positions_transformed_f32c, :per_char_positions_transformed_f32c, :scaled_color, :text_color, :font_per_char, :uniform_linewidth, :quad_scale, :visible)
                        if haskey(plot.attributes, key)
                            try
                                plot.attributes[key][]
                            catch
                            end
                        end
                    end
                end
            end

            dirty_sc, dirty_ax, dirty_pl = @lock screen.sync_lock begin
                sc = collect(screen.dirty_scenes)
                empty!(screen.dirty_scenes)
                ax = collect(screen.dirty_axes)
                empty!(screen.dirty_axes)
                pl = collect(screen.dirty_plots)
                empty!(screen.dirty_plots)
                (sc, ax, pl)
            end

            for sc in dirty_sc
                sid = UInt64(objectid(sc))
                sid in emitted_scenes && continue
                push!(emitted_scenes, sid)
                haskey(screen.id_to_scene, sid) || continue
                pid = isnothing(sc.parent) ? nothing : UInt64(objectid(sc.parent))
                push!(msgs, Dict{String, Any}(
                    "op" => "upsert_scene",
                    "scene" => _extract_scene_state(sc, pid),
                ))
            end

            if include_axes && !isnothing(screen.figure)
                _collect_figure_axes_msgs!(screen, screen.figure, msgs, emitted_axes)
            end

            for ax in dirty_ax
                aid = UInt64(objectid(ax))
                aid in emitted_axes && continue
                push!(emitted_axes, aid)
                _track_axis!(screen, ax)
                push!(msgs, Dict{String, Any}(
                    "op" => "upsert_axis_meta",
                    "axis" => _extract_axis_meta(ax),
                ))
            end

            if include_layout && !isnothing(screen.figure)
                if update_layout
                    try
                        Makie.GridLayoutBase.update!(screen.figure.layout)
                    catch
                    end
                end
                _collect_layout_meta_msg!(screen, screen.figure, msgs)
            end

            if !isempty(dirty_pl)
                for (sc, plot) in dirty_pl
                    pid = UInt64(objectid(plot))
                    pid in emitted_plots && continue
                    push!(emitted_plots, pid)
                    haskey(screen.id_to_plot, pid) || continue
                    z = get(screen.plot_zorder, pid, Int32(0))
                    insp_ov = get(screen.plot_effective_inspectable, pid, nothing)
                    msg, extras = _build_plot_payload(screen, sc, plot, pid, UInt64(objectid(sc)), z;
                        inspectable_override = insp_ov, sent_points = get(screen.sent_points, pid, UInt64(0)))
                    append!(msgs, extras)
                    !isnothing(msg) && push!(msgs, msg)
                end
            end

            return msgs
        finally
            screen.defer_flush[] = prev_defer
        end
    end
end

"""
    flush_updates!(screen; ack_seq = 0, include_layout = false, include_axes = false, update_layout = true, reconcile_tree = (include_axes || include_layout))

Push any pending scene, axis, or plot updates to the Rust viewer in one atomic batch. While a
viewer in a client still has messages to apply, the update waits for it, and the updates that
follow join it (see [`confirm!`](@ref)).
"""
function flush_updates!(
    screen;
    ack_seq::UInt64 = UInt64(0),
    include_layout::Bool = false,
    include_axes::Bool = false,
    update_layout::Bool = true,
    reconcile_tree::Bool = (include_axes || include_layout),
)
    ## Another task can flush only after this update is sent, so that the viewer gets the updates in
    ## the order in which they were collected.
    @lock FIGURE_LOCK begin
        (EXITING[] || isnothing(screen.viewer) || !screen.open || isnothing(screen.scene)) && return nothing
        ## `update_layout` only matters when the update has a layout.
        options = (; ack_seq, include_layout, include_axes, reconcile_tree, update_layout = include_layout && update_layout)
        ## One update with what any of the updates that waited asked for: `max` of two `Bool`s is `true` when one is.
        isnothing(screen.held_update) || (options = map(max, screen.held_update, options))
        if !ready(screen.viewer)
            screen.held_update = options
            return nothing
        end
        screen.held_update = nothing
        msgs = _collect_flush_msgs!(screen; options...)
        if !isempty(msgs) && !isnothing(screen.viewer) && screen.open
            _send_batch!(screen, msgs)
        end
    end
    return nothing
end
