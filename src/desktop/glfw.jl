# # GLFW
#
# GLFW is a C library that opens windows and gets the user's input. The viewer's library calls it, and Julia loads it from `GLFW_jll`.
#
# A program may use a copy of GLFW on one thread only. GLMakie uses the copy of `GLFW_jll` on Julia's main thread. On Linux and
# Windows, the viewer has a thread of its own for its windows, so it loads a second copy of the file:
#
#     GLMakie     ──▶ libglfw of `GLFW_jll`            ──▶ Julia's main thread
#     WgpuMakie   ──▶ copy in the scratch space        ──▶ the viewer's thread
#
# macOS allows windows only on the main thread, so there both use the same copy.

using GLFW_jll: GLFW_jll
using Scratch: @get_scratch!

@static if Sys.isapple()
    glfw_file() = GLFW_jll.libglfw_path
else
    function glfw_file()
        original = realpath(GLFW_jll.libglfw_path)
        ## The folder of the original is named after its contents.
        folder = mkpath(joinpath(@get_scratch!("glfw"), basename(dirname(dirname(original)))))
        file = joinpath(folder, "wgpumakie-" * basename(original))
        if !isfile(file)
            ## Another Julia can do the same at this moment, so the finished file appears at once.
            unfinished = tempname(folder)
            cp(original, unfinished)
            try
                mv(unfinished, file; force = true)
            catch
                isfile(file) || rethrow()
            end
        end
        return file
    end
end
const GLFW = Base.OncePerProcess{Ptr{Cvoid}}(() -> Libdl.dlopen(glfw_file()))
