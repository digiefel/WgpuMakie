# # Text that takes several keys
#
# GLFW gives each character that the user has completed, but neither tells of the text before that nor lets a program say where its cursor is. So this comes from
# the system:
#
#     macOS      the view of GLFW is the text field. It keeps the text, and here it learns the place of the cursor
#     Windows    the system shows the text itself, at the place that it gets here
#     Linux      nothing. With X11, the program for the input shows the text in a window of its own, and GLFW doesn't talk to it on Wayland.
#                Accents work, because GLFW composes them itself

@static if Sys.isapple()
    struct NativePoint
        x::Cdouble
        y::Cdouble
    end
    struct NativeRect
        x::Cdouble
        y::Cdouble
        width::Cdouble
        height::Cdouble
    end
    struct NativeRange
        start::Culong
        length::Culong
    end
    view_of(window) = send(Ptr{Cvoid}, window.native, "contentView")

    # AppKit asks where the text is on the screen, to open the list there. The method of GLFW gives the corner of the window.
    function place_of_text(view::Ptr{Cvoid}, ::Ptr{Cvoid}, ::NativeRange, ::Ptr{Cvoid})::NativeRect
        for window in values(WINDOWS)
            cursor = window.cursor
            (isnothing(cursor) || view_of(window) != view) && continue
            ## AppKit counts from the lower left corner.
            place = NativePoint(cursor.x, window.height / window.scale - cursor.y - cursor.height)
            x, y = (point = ccall(:objc_msgSend, NativePoint, (Ptr{Cvoid}, Ptr{Cvoid}, NativePoint), window.native, selector("convertPointToScreen:"), place); (point.x, point.y))
            return NativeRect(x, y, 0, cursor.height)
        end
        return NativeRect(0, 0, 0, 0)
    end

    # AppKit inserts the finished text here, which ends the text that the user composes. The method of GLFW passes the finished text on, but keeps the other one.
    function insert_text(view::Ptr{Cvoid}, method::Ptr{Cvoid}, text::Ptr{Cvoid}, range::NativeRange)::Cvoid
        send(Cvoid, view, "unmarkText")
        ccall(INSERT_OF_GLFW[], Cvoid, (Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}, NativeRange), view, method, text, range)
        return
    end
    const INSERT_OF_GLFW = Ref(C_NULL)

    # Put the two functions above in place of the methods of GLFW, for all its windows.
    function replace_methods!(view)
        kind = ccall(:object_getClass, Ptr{Cvoid}, (Ptr{Cvoid},), view)
        replace!(name, found, types) = ccall(:class_replaceMethod, Ptr{Cvoid}, (Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}, Cstring), kind, selector(name), found, types)
        replace!("firstRectForCharacterRange:actualRange:", @cfunction(place_of_text, NativeRect, (Ptr{Cvoid}, Ptr{Cvoid}, NativeRange, Ptr{Cvoid})),
            "{CGRect={CGPoint=dd}{CGSize=dd}}@:{_NSRange=QQ}^{_NSRange=QQ}")
        INSERT_OF_GLFW[] = replace!("insertText:replacementRange:", @cfunction(insert_text, Cvoid, (Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}, NativeRange)), "v@:@{_NSRange=QQ}")
        return
    end
    function set_cursor!(window::Window, cursor)
        view, had_cursor = view_of(window), !isnothing(window.cursor)
        window.cursor = cursor
        if isnothing(cursor)
            had_cursor && send(Bool, view, "hasMarkedText") || return
            send(Cvoid, send(Ptr{Cvoid}, view, "inputContext"), "discardMarkedText")
            send(Cvoid, view, "unmarkText")
        elseif !had_cursor
            INSERT_OF_GLFW[] == C_NULL && replace_methods!(view)
        else
            send(Cvoid, send(Ptr{Cvoid}, view, "inputContext"), "invalidateCharacterCoordinates")
        end
        return
    end

    # While the user composes a text, its keys choose from the list and edit that text, so only AppKit gets them. GLFW would tell of them as well.
    function takes_key(window::Window, event)
        isnothing(window.cursor) && return false
        view = view_of(window)
        return send(Bool, view, "hasMarkedText") && send(Bool, send(Ptr{Cvoid}, view, "inputContext"), "handleEvent:", event)
    end

    # The text of the view of GLFW, which is a string with a style, or null before the first one.
    function read_composed!(window::Window)
        isnothing(window.cursor) && isempty(window.composed) && return
        view, marked = view_of(window), Ref(C_NULL)
        send(Bool, view, "hasMarkedText") && ccall(:object_getInstanceVariable, Ptr{Cvoid}, (Ptr{Cvoid}, Cstring, Ptr{Ptr{Cvoid}}), view, "markedText", marked)
        text = marked[] == C_NULL ? "" : unsafe_string(Ptr{UInt8}(send(Ptr{Cvoid}, send(Ptr{Cvoid}, marked[], "string"), "UTF8String")))
        text == window.composed && return
        window.composed = text
        foreach(character -> note!(window, Composed(character)), "\0" * text)
        return
    end
elseif Sys.iswindows()
    # The structure `COMPOSITIONFORM` of Windows: how to place the text, where, and an area that is not used here.
    struct CompositionForm
        style::UInt32
        x::Int32
        y::Int32
        area::NTuple{4, Int32}
    end
    const AT_POINT, IME_CONTROL, SET_COMPOSITION_WINDOW = UInt32(2), UInt32(0x0283), UInt(0x000c)
    function set_cursor!(window::Window, cursor)
        window.cursor = cursor
        isnothing(cursor) && return
        form = Ref(CompositionForm(AT_POINT, round(Int32, cursor.x * window.scale), round(Int32, cursor.y * window.scale), (0, 0, 0, 0)))
        ## The window belongs to the thread of the library, which gets this as a message.
        composer = @ccall "imm32".ImmGetDefaultIMEWnd(window.native::Ptr{Cvoid})::Ptr{Cvoid}
        @ccall "user32".SendMessageW(composer::Ptr{Cvoid}, IME_CONTROL::UInt32, SET_COMPOSITION_WINDOW::UInt, form::Ptr{CompositionForm})::Int
        return
    end
else
    set_cursor!(window::Window, cursor) = (window.cursor = cursor; nothing)
end
Sys.isapple() || (read_composed!(::Window) = nothing)
