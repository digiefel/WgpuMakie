# The first use of each viewer in a new Julia session, three times: sh first.sh
for turn in 1 2 3; do for viewer in rust julia; do julia --project=. first.jl $viewer 2>&1 | grep "RESULT\|ERROR"; done; done
