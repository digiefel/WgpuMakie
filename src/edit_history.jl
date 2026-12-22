# Undo and redo of the edits that an editor makes in a figure. Each edit saves the value from before
# it, such as the title of an axis, or the `Graphic` of a Grafico plot. Undo exchanges this value and
# the present one, and so does redo:
#
#     the user types "Rain" over "Wind"   figure: "Rain"    done: ["Wind"]    undone: []
#     undo!                               figure: "Wind"    done: []          undone: ["Rain"]
#     redo!                               figure: "Rain"    done: ["Wind"]    undone: []

"An edit that undo and redo can exchange with the state of the figure."
mutable struct Edit
    # What the edit changes, or `nothing` if the next edit never continues it.
    const subject::Any
    # When the edit, or the last one that continued it, ran.
    time::Float64
    # Exchanges the saved value and the one that the figure has.
    const exchange!::Any
end

struct EditHistory
    done::Vector{Edit}
    undone::Vector{Edit}
end
EditHistory() = EditHistory(Edit[], Edit[])

const LONGEST_HISTORY = 256

# A drag of a number sends many edits. Those of one setting that follow each other within this many
# seconds are undone together.
const SAME_EDIT_SECONDS = 1.0

function save_edit!(history::EditHistory, subject, exchange!; now = time())
    empty!(history.undone)
    if subject !== nothing && !isempty(history.done)
        last_edit = last(history.done)
        if last_edit.subject == subject && now - last_edit.time < SAME_EDIT_SECONDS
            last_edit.time = now
            return
        end
    end
    push!(history.done, Edit(subject, now, exchange!))
    length(history.done) > LONGEST_HISTORY && popfirst!(history.done)
    return
end

Base.empty!(history::EditHistory) = (empty!(history.done); empty!(history.undone); history)

# Exchange the last edit of `from`, and move it to `to`. An edit that fails, for example because the
# code has deleted its plot, leaves the history.
function exchange_last!(from::Vector{Edit}, to::Vector{Edit})
    edit = pop!(from)
    edit.exchange!()
    ## The next edit of the same setting is a new one.
    edit.time = -Inf
    push!(to, edit)
    return
end

"A function that exchanges `before` and the value that `present()` returns, which `set!(value)` changes."
function exchange(present, set!, before)
    saved = Ref{Any}(before)
    return function ()
        now = present()
        set!(saved[])
        saved[] = now
    end
end

# The value of a setting of a plot as the user wrote it, such as `:red`. Makie keeps the color itself
# in the plot's output.
function written_value(plot::AbstractPlot, key::Symbol)
    input = get(plot.attributes.inputs, key, nothing)
    value = input === nothing ? nothing : Makie.to_value(input.value)
    return value === nothing || value === :cycled || value isa Makie.Automatic ? getproperty(plot, key)[] : value
end

# What undoes the command `cmd` in a figure that Grafico did not draw, or `nothing` for a command
# that changes nothing. The command runs after this.
function plain_exchange(screen, kind::String, cmd::Dict{String, Any})
    if kind == "set_axis_attr"
        axis = _find_axis(screen, cmd["axis_id"])
        axis === nothing && return nothing
        key = Symbol(cmd["key"])
        return exchange(() -> getproperty(axis, key)[], value -> _set_axis_attr!(screen, axis, key, value), getproperty(axis, key)[])
    elseif kind == "set_plot_attr"
        plot = get(screen.id_to_plot, UInt64(cmd["plot_id"]), nothing)
        plot === nothing && return nothing
        key = Symbol(cmd["key"])
        return exchange(() -> written_value(plot, key), value -> _set_plot_attr!(screen, plot, key, value), written_value(plot, key))
    elseif kind in ("change_layout", "restore_layout", "set_layout_attr")
        root() = arrangement(screen.figure.layout)
        return exchange(root, saved -> _restore_layout!(screen, saved), root())
    end
    lines() = [(line, line.code, line.plot !== nothing) for line in screen.annotations]
    return exchange(lines, saved -> _restore_annotations!(screen, saved), lines())
end
