# Which way of telling Windows the place of the text works, with and without focus, from the thread of the window and from another one.
struct Form; style::UInt32; x::Int32; y::Int32; area::NTuple{4, Int32}; end
struct Msg; hwnd::Ptr{Cvoid}; message::UInt32; w::UInt; l::Int; time::UInt32; x::Int32; y::Int32; private::UInt32; end
wide(s) = push!(transcode(UInt16, s), 0)
pump() = (m = Ref{Msg}(); while (@ccall "user32".PeekMessageW(m::Ptr{Msg}, C_NULL::Ptr{Cvoid}, 0::UInt32, 0::UInt32, 1::UInt32)::Cint) != 0
    @ccall "user32".DispatchMessageW(m::Ptr{Msg})::Int; end)
const window, stop = Ref(C_NULL), Threads.Atomic{Bool}(false)
composer() = @ccall "imm32".ImmGetDefaultIMEWnd(window[]::Ptr{Cvoid})::Ptr{Cvoid}
control(kind, form) = @ccall gc_safe=true "user32".SendMessageW(composer()::Ptr{Cvoid}, 0x0283::UInt32, kind::UInt, form::Ptr{Form})::Int
function by_message(label, x)
    set = control(0x000c, Ref(Form(2, x, 20, (0,0,0,0)))); form = Ref(Form(0,0,0,(0,0,0,0))); got = control(0x000b, form)
    println(label, ": message set returns ", set, ", get returns ", got, ", x = ", form[].x, " (wanted ", x, ")"); by_context(label, nothing)
end
function by_context(label, x)
    c = @ccall "imm32".ImmGetContext(window[]::Ptr{Cvoid})::Ptr{Cvoid}
    set = isnothing(x) ? "-" : @ccall "imm32".ImmSetCompositionWindow(c::Ptr{Cvoid}, Ref(Form(2, x, 20, (0,0,0,0)))::Ptr{Form})::Cint
    form = Ref(Form(0,0,0,(0,0,0,0))); got = @ccall "imm32".ImmGetCompositionWindow(c::Ptr{Cvoid}, form::Ptr{Form})::Cint
    println(label, ": context ", c, " set ", set, " get ", got, " x = ", form[].x, " (wanted ", x, ")")
    @ccall "imm32".ImmReleaseContext(window[]::Ptr{Cvoid}, c::Ptr{Cvoid})::Cint
end
focus() = (println("focus -> ", @ccall("user32".SetForegroundWindow(window[]::Ptr{Cvoid})::Cint)); @ccall("user32".SetFocus(window[]::Ptr{Cvoid})::Ptr{Cvoid}); pump(); println("focused: ", @ccall("user32".GetFocus()::Ptr{Cvoid}) == window[]))
println("layout ", @ccall("user32".GetKeyboardLayout(0::UInt32)::Ptr{Cvoid}))
const ready = Channel{Int}(1)
Threads.@threads :static for i in 1:2
    if i == 1
        window[] = @ccall "user32".CreateWindowExW(0::UInt32, wide("EDIT")::Ptr{UInt16}, wide("probe")::Ptr{UInt16}, 0x10cf0000::UInt32, 0::Cint, 0::Cint, 400::Cint, 300::Cint, C_NULL::Ptr{Cvoid}, C_NULL::Ptr{Cvoid}, C_NULL::Ptr{Cvoid}, C_NULL::Ptr{Cvoid})::Ptr{Cvoid}
        println("window ", window[], " composer ", composer()); pump()
        by_message("own thread, before focus", 31); by_context("own thread, before focus", 32)
        focus()
        by_message("own thread, focused", 41); by_context("own thread, focused", 42)
        put!(ready, 1)
        t = time(); while !stop[] && time() - t < 20; pump(); sleep(0.005); end
    else
        take!(ready)
        by_message("other thread, focused", 51); by_context("other thread, focused", 52)
        stop[] = true
    end
end
