# Reactive Scene, Axis, and Plot synchronization from Julia to the Rust viewer.

# How far the viewer moves the scene, and the scenes inside it, to the right and up. The contents of the
# scene stay the same, so a scroll sends one number. A camera with the field `scroll_offset`, such as that
# of a `ScrollArea` of Grafico, sets it.
scroll_offset(scene::Scene) = scroll_offset(Makie.cameracontrols(scene))
scroll_offset(camera) = hasproperty(camera, :scroll_offset) ? camera.scroll_offset : nothing
scene_offset(scene::Scene) = (offset = scroll_offset(scene); isnothing(offset) ? Vec2f(0) : Vec2f(offset[]))

function scene_message!(batch::Batch, scene::Scene)
    camera, controls = scene.camera, Makie.cameracontrols(scene)
    area = Makie.viewport(scene)[]
    message = open_message!(batch, "upsert_scene")
    state = open!(batch, "scene")
    field!(batch, "id", UInt64(objectid(scene)))
    field!(batch, "parent", isnothing(scene.parent) ? nothing : UInt64(objectid(scene.parent)))
    floats!(batch, "viewport", (minimum(area)..., widths(area)...), 4)
    color!(batch, "background", scene.backgroundcolor[])
    field!(batch, "clear", Bool(Makie.to_value(scene.clear)))
    field!(batch, "visible", Bool(Makie.to_value(scene.visible)))
    field!(batch, "z", Float32(scene.transformation.model[][3, 4]))
    floats!(batch, "scroll", scene_offset(scene), 2)
    view = open!(batch, "camera")
    floats!(batch, "view", camera.view[], 16)
    floats!(batch, "projection", camera.projection[], 16)
    floats!(batch, "projectionview", camera.projectionview[], 16)
    floats!(batch, "eyeposition", camera.eyeposition[], 3)
    floats!(batch, "resolution", camera.resolution[], 2)
    camera_controls!(batch, controls)
    close!(batch, view)
    lights!(batch, scene)
    close!(batch, state)
    close!(batch, message)
    return
end

function camera_controls!(batch, controls::Makie.Camera3D)
    field!(batch, "is_3d", true)
    floats!(batch, "lookat", controls.lookat[], 3)
    floats!(batch, "upvector", controls.upvector[], 3)
    field!(batch, "fov", Float32(controls.fov[]))
    field!(batch, "near", Float32(controls.near[]))
    field!(batch, "far", Float32(controls.far[]))
    return
end
function camera_controls!(batch, controls)
    field!(batch, "is_3d", false)
    floats!(batch, "lookat", (0, 0, 0), 3)
    floats!(batch, "upvector", (0, 1, 0), 3)
    field!(batch, "fov", 45.0f0)
    field!(batch, "near", 0.1f0)
    field!(batch, "far", 100.0f0)
    return
end

function lights!(batch, scene)
    given(name, default) = haskey(scene.compute, name) ? scene.compute[name][] : default
    all_lights = try
        Makie.get_lights(scene)
    catch
        Makie.AbstractLight[]
    end
    is_point(light) = light isa Union{Makie.PointLight, Makie.SpotLight}
    is_directional(light) = light isa Makie.DirectionalLight
    lights = open!(batch, "lights")
    color!(batch, "ambient", given(:ambient_color, RGBf(0.3, 0.3, 0.3)), 3)
    color!(batch, "dir_color", given(:dirlight_color, RGBf(0.8, 0.8, 0.8)), 3)
    floats!(batch, "dir_direction", given(:dirlight_direction, Vec3f(1, 1, 1)), 3)
    field!(batch, "camera_relative", Bool(given(:dirlight_cam_relative, false)))
    for (name, belongs) in (("dir_lights", is_directional), ("point_lights", is_point))
        name!(batch, name)
        list!(batch, count(belongs, all_lights))
        for light in all_lights
            belongs(light) && light!(batch, light)
        end
    end
    close!(batch, lights)
    return
end

function light!(batch::Batch, light::Makie.DirectionalLight)
    fields = open!(batch)
    color!(batch, "color", light.color, 3)
    floats!(batch, "direction", light.direction, 3)
    field!(batch, "camera_relative", Bool(light.camera_relative))
    close!(batch, fields)
    return
end
function light!(batch::Batch, light::Union{Makie.PointLight, Makie.SpotLight})
    fields = open!(batch)
    color!(batch, "color", light.color, 3)
    floats!(batch, "position", light.position, 3)
    floats!(batch, "attenuation", light isa Makie.PointLight ? light.attenuation : (1, 0), 2)
    close!(batch, fields)
    return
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

function axis_message!(batch::Batch, ax::Makie.Axis)
    limits = ax.finallimits[]
    (x0, y0), (x1, y1) = minimum(limits), maximum(limits)
    rx0, rx1 = _axis_dim_reset_limits(ax, 1, Float64(x0), Float64(x1))
    ry0, ry1 = _axis_dim_reset_limits(ax, 2, Float64(y0), Float64(y1))
    message = open_message!(batch, "upsert_axis_meta")
    axis = open!(batch, "axis")
    field!(batch, "axis_id", UInt64(objectid(ax)))
    field!(batch, "data_scene_id", UInt64(objectid(ax.scene)))
    field!(batch, "block_scene_id", UInt64(objectid(ax.blockscene)))
    field!(batch, "limits", map(Float64, (x0, y0, x1, y1)))
    field!(batch, "reset_limits", (rx0, ry0, rx1, ry1))
    field!(batch, "xscale", pack_axis_scale(ax.xscale[]))
    field!(batch, "yscale", pack_axis_scale(ax.yscale[]))
    field!(batch, "xreversed", Bool(ax.xreversed[]))
    field!(batch, "yreversed", Bool(ax.yreversed[]))
    rescaling = ax.scene.float32convert.scaling[]
    scaling = open!(batch, "rescaling")
    field!(batch, "scale", (Float64(rescaling.scale[1]), Float64(rescaling.scale[2])))
    field!(batch, "offset", (Float64(rescaling.offset[1]), Float64(rescaling.offset[2])))
    close!(batch, scaling)
    outside = ax.layoutobservables.protrusions[]
    floats!(batch, "protrusions", (outside.left, outside.right, outside.bottom, outside.top), 4)
    field!(batch, "xaxis_top", ax.xaxisposition[] === :top)
    field!(batch, "yaxis_right", ax.yaxisposition[] === :right)
    for (name, linked) in (("linked_x", ax.xaxislinks), ("linked_y", ax.yaxislinks))
        name!(batch, name)
        list!(batch, length(linked))
        foreach(other -> value!(batch, UInt64(objectid(other))), linked)
    end
    name!(batch, "makie_tick_plot_ids")
    list!(batch, 0)
    field!(batch, "custom_xticks", ax.xticks[] !== Makie.automatic)
    field!(batch, "custom_yticks", ax.yticks[] !== Makie.automatic)
    field!(batch, "xlabel", string(ax.xlabel[]))
    field!(batch, "ylabel", string(ax.ylabel[]))
    field!(batch, "title", string(ax.title[]))
    decorations = open!(batch, "decorations")
    field!(batch, "xgridvisible", Bool(ax.xgridvisible[]))
    field!(batch, "ygridvisible", Bool(ax.ygridvisible[]))
    field!(batch, "xminorgridvisible", Bool(ax.xminorgridvisible[]))
    field!(batch, "yminorgridvisible", Bool(ax.yminorgridvisible[]))
    field!(batch, "xticksvisible", Bool(ax.xticksvisible[]))
    field!(batch, "yticksvisible", Bool(ax.yticksvisible[]))
    field!(batch, "xminorticksvisible", Bool(ax.xminorticksvisible[]))
    field!(batch, "yminorticksvisible", Bool(ax.yminorticksvisible[]))
    field!(batch, "topspinevisible", Bool(ax.topspinevisible[]))
    field!(batch, "rightspinevisible", Bool(ax.rightspinevisible[]))
    field!(batch, "bottomspinevisible", Bool(ax.bottomspinevisible[]))
    field!(batch, "leftspinevisible", Bool(ax.leftspinevisible[]))
    close!(batch, decorations)
    close!(batch, axis)
    close!(batch, message)
    return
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

# Notes which attributes of a plot Makie changed since the last update. An update takes `names` and
# leaves its own empty set, `taken`, in their place.
mutable struct _PlotDirtyHook
    const screen::Any
    const scene::Scene
    const plot::AbstractPlot
    names::Set{Symbol}
    taken::Set{Symbol}
end
_PlotDirtyHook(screen, scene, plot) = _PlotDirtyHook(screen, scene, plot, Set{Symbol}(), Set{Symbol}())
function (h::_PlotDirtyHook)(names)
    @lock h.screen.sync_lock begin
        isempty(h.names) && !isempty(names) && push!(h.screen.changed_plots, h)
        union!(h.names, names)
    end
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
            ## Before the listener of Makie, which removes most of the names.
            obs_fn = on(_PlotDirtyHook(screen, scene, plot), plot.attributes.onchange; priority = 1000)
            screen.plot_observers[pid] = (plot, obs_fn)
        end
    end
    for child in plot.plots
        _register_plot_observers!(screen, scene, child)
    end
    return nothing
end

function _collect_scene_plots!(screen, scene::Scene, plots::Vector{Plot}, msgs::Batch, z_counter::Ref{Int32}, parent_inspectable::Bool = true)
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
            plot_message!(msgs, screen, scene, plot, pid, z; inspectable_override = eff_inspectable)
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
        on(_SceneDirtyHook(screen, scene, parent_id, true), scene.transformation.model),
        on(_SceneDirtyHook(screen, scene, parent_id, false), scene.camera.projectionview),
        on(_SceneDirtyHook(screen, scene, parent_id, false), scene.camera.eyeposition),
        on(_SceneDirtyHook(screen, scene, parent_id, false), scene.compute.onchange),
    ]
    camera = Makie.cameracontrols(scene)
    offset = scroll_offset(camera)
    offset === nothing || push!(obs_list, on(_SceneDirtyHook(screen, scene, parent_id, true), offset))
    screen.scene_observers[sid] = obs_list
    return nothing
end

function _mark_scene_dirty!(screen, scene::Scene, parent_id::Union{Nothing, UInt64}; force::Bool = false)
    !force && screen.syncing_from_viewer[] && return
    @lock screen.sync_lock push!(screen.dirty_scenes, scene)
    _schedule_flush!(screen)
    return
end

function _collect_subtree_msgs!(screen, scene::Scene, parent_id::Union{Nothing, UInt64}, msgs::Batch, z_counter::Ref{Int32} = Ref(Int32(0)))
    sid = UInt64(objectid(scene))
    screen.id_to_scene[sid] = scene
    _register_scene_observers!(screen, scene, parent_id)

    scene_message!(msgs, scene)
    _collect_scene_plots!(screen, scene, scene.plots, msgs, z_counter)

    for child in scene.children
        _collect_subtree_msgs!(screen, child, sid, msgs, z_counter)
    end
    return nothing
end

function _sync_subtree!(screen, scene::Scene, parent_id::Union{Nothing, UInt64}, z_counter::Ref{Int32} = Ref(Int32(0)))
    msgs = Batch(screen)
    _collect_subtree_msgs!(screen, scene, parent_id, msgs, z_counter)

    if !isempty(msgs) && !isnothing(screen.viewer) && screen.open
        _send_batch!(screen, msgs)
    end
    return nothing
end

# Send `msgs`, which can draw or remove plots, and then note the points that the viewer has.
function _send_batch!(screen, msgs::Batch)
    @lock FIGURE_LOCK begin
        send_msg!(screen.viewer, msgs)
        foreach(((plot, points),) -> screen.sent_points[plot] = points, msgs.points)
        for plot in msgs.removed
            delete!(screen.sent_points, plot)
            delete!(screen.sent_values, plot)
        end
    end
    return nothing
end

# Make `screen` follow `ax`: a change of its limits goes to the viewer, and a scroll over it zooms
# or pans as `screen.config.scroll` says. An axis made after the figure is displayed, as
# `hist(fig[1, 1], data)` in the REPL, comes here too.
function _track_axis!(screen, ax::Makie.Axis)
    aid = UInt64(objectid(ax))
    screen.id_to_axis[aid] = ax
    _set_scroll!(ax, Val(screen.config.scroll))
    if !haskey(screen.axis_observers, aid)
        screen.axis_observers[aid] = [on(_AxisDirtyHook(screen, ax), ax.finallimits)]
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
    msgs = Batch(screen)
    _collect_figure_axes_msgs!(screen, figure, msgs)
    _collect_layout_meta_msg!(screen, figure, msgs)
    _send_batch!(screen, msgs)
    return nothing
end

function _collect_figure_axes_msgs!(
    screen,
    figure::Union{Nothing, Makie.Figure},
    msgs::Batch,
    emitted_axes::Union{Nothing, Set{UInt64}} = nothing,
)
    isnothing(figure) && return nothing
    live_axes = Set{UInt64}()
    for blk in figure.content
        if blk isa Makie.Axis
            aid = UInt64(objectid(blk))
            push!(live_axes, aid)
            _track_axis!(screen, blk)
            axis_message!(msgs, blk)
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
                for observer in o
                    Observables.off(observer)
                end
            end
        end
    end
    return nothing
end

function _collect_layout_meta_msg!(
    screen,
    figure::Union{Nothing, Makie.Figure},
    msgs::Batch,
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
    msgs::Batch,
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
            ## The viewer draws the plots of a scene from the lowest `z_order` to the highest. A plot keeps
            ## the one that the viewer has, unless a plot now stands before it with the same or a higher one.
            is_new = !haskey(screen.id_to_plot, pid)
            drawn_z = get(screen.plot_zorder, pid, Int32(0))
            z = z_counter[] = max(z_counter[] + Int32(1), drawn_z)
            is_new || z == drawn_z || @lock screen.sync_lock push!(screen.dirty_plots, (scene, plot))
            screen.id_to_plot[pid] = plot
            screen.plot_effective_inspectable[pid] = eff_inspectable
            screen.plot_zorder[pid] = z
            if is_new
                plot_message!(msgs, screen, scene, plot, pid, z; inspectable_override = eff_inspectable)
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
    msgs::Batch,
    emitted_scenes::Set{UInt64},
    emitted_plots::Set{UInt64},
)
    sid = UInt64(objectid(scene))
    push!(live_scenes, sid)
    is_new = !haskey(screen.id_to_scene, sid)
    screen.id_to_scene[sid] = scene
    if is_new
        _register_scene_observers!(screen, scene, parent_id)
        scene_message!(msgs, scene)
        push!(emitted_scenes, sid)
    end
    _walk_live_plots!(screen, scene, scene.plots, live_plots, msgs, emitted_plots, Ref(Int32(0)))
    for child in scene.children
        _walk_live_scenes!(screen, child, sid, live_scenes, live_plots, msgs, emitted_scenes, emitted_plots)
    end
    return nothing
end

function _reconcile_live_tree!(
    screen,
    msgs::Batch,
    emitted_plots::Set{UInt64},
    emitted_scenes::Set{UInt64},
)
    isnothing(screen.scene) && return nothing
    live_scenes = Set{UInt64}()
    live_plots = Set{UInt64}()
    _walk_live_scenes!(screen, screen.scene, nothing, live_scenes, live_plots, msgs, emitted_scenes, emitted_plots)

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
            push_removed_plot!(msgs, pid)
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

# Write the changes since the last update into `msgs`.
function _collect_flush_msgs!(
    screen,
    msgs::Batch;
    ack_seq::UInt64 = UInt64(0),
    include_layout::Bool = false,
    include_axes::Bool = false,
    update_layout::Bool = true,
    reconcile_tree::Bool = (include_axes || include_layout),
)
    isnothing(screen.scene) && return msgs
    @lock FIGURE_LOCK begin
        prev_defer = screen.defer_flush[]
        screen.defer_flush[] = true
        try
            ## The messages that `msgs` already holds may be older than the changes.
            foreach(empty!, (msgs.scenes_sent, msgs.axes_sent, msgs.plots_sent))

            if ack_seq > 0
                push!(msgs, Dict{String, Any}("op" => "ack_interaction", "seq" => ack_seq))
            end

            if screen.tree_dirty[] || reconcile_tree
                screen.tree_dirty[] = false
                _reconcile_live_tree!(screen, msgs, msgs.plots_sent, msgs.scenes_sent)
            end

            taken = screen.taken
            @lock screen.sync_lock begin
                take_all!(taken.scenes, screen.dirty_scenes)
                take_all!(taken.axes, screen.dirty_axes)
                take_all!(taken.plots, screen.dirty_plots)
                take_all!(taken.changed, screen.changed_plots)
                for hook in taken.changed
                    hook.names, hook.taken = empty!(hook.taken), hook.names
                end
            end

            for sc in taken.scenes
                sid = UInt64(objectid(sc))
                sid in msgs.scenes_sent && continue
                push!(msgs.scenes_sent, sid)
                haskey(screen.id_to_scene, sid) && scene_message!(msgs, sc)
            end

            if include_axes && !isnothing(screen.figure)
                _collect_figure_axes_msgs!(screen, screen.figure, msgs, msgs.axes_sent)
            end

            for ax in taken.axes
                aid = UInt64(objectid(ax))
                aid in msgs.axes_sent && continue
                push!(msgs.axes_sent, aid)
                _track_axis!(screen, ax)
                axis_message!(msgs, ax)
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

            for (sc, plot) in taken.plots
                changed_plot_message!(msgs, screen, sc, plot)
            end
            for hook in taken.changed
                payload_changed(screen, hook.plot, hook.taken) && changed_plot_message!(msgs, screen, hook.scene, hook.plot)
            end

            return msgs
        finally
            screen.defer_flush[] = prev_defer
        end
    end
end

# Move what `from` holds into the list `to`, which keeps its memory from the last update.
function take_all!(to::Vector, from)
    append!(empty!(to), from)
    empty!(from)
    return to
end

function changed_plot_message!(msgs, screen, scene, @nospecialize(plot))
    id = UInt64(objectid(plot))
    (id in msgs.plots_sent || !haskey(screen.id_to_plot, id)) && return
    push!(msgs.plots_sent, id)
    plot isa Makie.ComputePlots || return
    plot_message!(msgs, screen, scene, plot, id, get(screen.plot_zorder, id, Int32(0));
        inspectable_override = get(screen.plot_effective_inspectable, id, nothing), sent_points = get(screen.sent_points, id, UInt64(0)))
    return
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
        msgs = _collect_flush_msgs!(screen, empty!(screen.batch); options...)
        if !isempty(msgs) && !isnothing(screen.viewer) && screen.open
            _send_batch!(screen, msgs)
            isempty(Observables.listeners(screen.updated)) || notify(screen.updated)
        end
    end
    return nothing
end
