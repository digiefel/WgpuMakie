#!/bin/sh
# From the root of a checkout: builds the library, then times each setting alone. Results: trial/alone-mac.txt
# ONLY='<regex>' and MOST=<points> narrow it down.
set -e
julia --project=gen/core gen/core/build.jl library
for setting in none aaa gbaa fxaa msaa; do julia --project=. trial/times-alone.jl $setting trial/alone-mac.txt; done
