# # Where the parts are
#
# `save` leaves out of `core.wasm` what the figures of a webpage don't need. For that, it has to know where each function of the file is, and which others it
# calls. This writes the list:
#
#     {
#       "functions": [[1021, 1388], [1390, 2204, 0, 7], …],                      the first and the last byte of each function, and the functions of the file that it calls
#       "exports": { "viewer_open": 12, … },                                     the functions that JavaScript calls
#       "parts": [
#         { "name": "order", "bit": 256, "functions": [40, 41], "shaders": [[150200, 153707], …] },     the functions that nobody calls without this part, and its shaders
#         …
#       ]
#     }
#
# Bytes and functions count from 0. `bit` tells the core that it has the part, and is 0 for a function of Makie, which only JavaScript calls. If `save` leaves out `order`, it also leaves out all functions that only 40 and 41 call.
import JSON

# The beginning of the name that Julia gives a compiled function. A number follows.
compiled_name(f) = "julia_" * replace(string(nameof(f)), "!" => "_")

# Write the list for the file with these `bytes` to `path`, and return the path. `text` is the same program as text, with the names of its functions.
function write_parts(path, text, bytes, parts)
    functions = split(text, "\n (func \$")[2:end]
    name(code) = match(r"^[^\s()]+", code).match
    numbers = Dict(name(code) => i - 1 for (i, code) in enumerate(functions))
    calls = [sort!(unique(numbers[call[1]] for call in eachmatch(r"\((?:return_)?call \$([^\s()]+)", code) if haskey(numbers, call[1]))) for code in functions]
    places = places_of_functions(bytes)
    @assert length(places) == length(functions) && !contains(text, r"call_indirect|ref\.func")
    exports = Dict(export_[1] => numbers[export_[2]] for export_ in eachmatch(r"\(export \"([^\"]+)\" \(func \$([^\s()]+)\)\)", text))
    ## All shaders are in one table, which has one place in the file.
    table = first(something(findfirst(ViewerCore.TABLE, bytes), 1:0)) - 1
    function numbers_of(f)
        haskey(exports, string(nameof(f))) && return [exports[string(nameof(f))]]
        found = [number for (name, number) in numbers if contains(name, Regex("^$(compiled_name(f))_\\d+"))]
        return isempty(found) ? error("$(nameof(f)) is not a function of its own in the compiled program.") : found
    end
    function place_of(shader)
        first = table + Int(ViewerCore.place_of(shader, 1) - ViewerCore.table())
        return [first, first + length(shader) - 1]
    end
    write(path, JSON.json((; functions = [[place; own] for (place, own) in zip(places, calls)], exports,
        parts = [(; part.name, bit = part.name in ViewerCore.PART_NAMES ? ViewerCore.bit_of(part.name) : 0, functions = reduce(vcat, numbers_of.(part.functions); init = Int[]), shaders = place_of.(part.shaders)) for part in parts])))
    return path
end

# The first and the last byte of each function in a WebAssembly file, without the number before it that gives its length.
function places_of_functions(bytes)
    at = 9
    ## A number has 7 bits in each byte, the lowest ones first.
    function number!()
        value = shift = 0
        while true
            byte = bytes[at]
            at += 1
            value |= Int(byte & 0x7f) << shift
            shift += 7
            byte < 0x80 && return value
        end
    end
    ## The section with the number 10 has the functions.
    while bytes[at] != 10
        at += 1
        length = number!()
        at += length
    end
    at += 1
    number!()
    return map(1:number!()) do _
        length = number!()
        at += length
        [at - length - 1, at - 2]
    end
end
