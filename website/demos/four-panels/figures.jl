# The composite figure after each part of the program that its page shows.
include("../../scripts/page.jl")
let program = first(split(read(joinpath(@__DIR__, "four-panels.jl"), String), r"^display"m)), (start, parts...) = split(program, r"^(?=# ## )"m)
    for k in 1:length(parts)
        space = Module()
        set_theme!()
        Base.include_string(space, start * join(parts[1:k]), "four-panels.jl")
        save_page("four-panels/step-$k", Base.invokelatest(getglobal, space, :fig))
    end
end
