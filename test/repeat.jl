using Test
# Each run leaves a window open, so all runs but the first open theirs beside another one.
for i in 1:8
    try
        include(ARGS[1])
        println("TRIAL ", ARGS[1], " passed")
    catch fault
        println("TRIAL ", ARGS[1], " failed")
    end
end
