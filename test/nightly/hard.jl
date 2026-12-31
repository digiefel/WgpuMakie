# The hard plots of test/stress, with ten times their data.
include("../stress/plots.jl")

function hard(plot::StressPlot)
    return "hard: $(plot.name)" => function ()
        parts = plot.draw(plot.state(0, 10))
        states = [plot.state(k, 10) for k in 0:plot.steps]
        return parts.fig, i -> plot.steps > 0 && plot.change!(parts, states[1 + i % length(states)])
    end
end
const HARD_PLOTS = hard.(STRESS_PLOTS)
