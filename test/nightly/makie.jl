# The plots of Makie's own picture tests, which are the package ReferenceTests in the repository of Makie.
using ReferenceTests, ReferenceTests.Test

# ReferenceTests calls this for each plot, to save its picture.
ReferenceTests.save_result(path::String, figure::Makie.FigureLike) = (measure("Makie: $(basename(path))", figure; seconds = 0.3); true)
ReferenceTests.save_result(path::String, stepper::Makie.RamStepper) = (measure("Makie: $(basename(path))", stepper.figlike; seconds = 0.3); true)
# The videos and the other files.
ReferenceTests.save_result(::String, _) = true

# Some plots need another backend. Test reports them, and throws an error at the end.
try
    ReferenceTests.@include_reference_tests WgpuMakie joinpath(pkgdir(ReferenceTests), "src", "tests", "refimages.jl")
catch error
    error isa Test.TestSetException || rethrow()
end
