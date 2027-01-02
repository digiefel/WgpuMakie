#!/bin/sh
# From the root of a checkout: builds the library, then times how each setting of antialiasing scales. Results in trial/scaling-mac: times.txt and pictures.
set -e
julia --project=gen/core gen/core/build.jl library
rm -rf trial/scaling-mac
julia --project=. trial/scaling.jl trial/scaling-mac
