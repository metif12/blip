# syntax=docker/dockerfile:1

# blip on Alpine.
#
# Three images, one for each toolchain the project is willing to stand behind,
# and they are meant to be the same. What that means concretely: the V compiler
# is stock 0.5.3 in all three, because a project that builds on one V and
# ships another cannot claim to be the same language. `-cc gcc` everywhere,
# matching the README.
#
# The compiler comes from the official release tag, built from source on
# this image: the 0.5.3 linux archive cannot run here (its binary needs
# GLIBC_2.34 pthread symbols that musl+gcompat does not provide), so the
# archive is fetched on glibc images only. Building V means bootstrapping
# it, and the bootstrap needs its own C toolchain plus a contemporary vc
# snapshot -- a second pin hiding inside the first. `make` fetches vc and
# compiles a musl-native v, which is also the compiler that then builds
# blip below.

FROM alpine:3.21

# build-base is gcc, make and the rest of the C toolchain. git fetches the
# V sources at the pinned tag (plus the vc bootstrap `make` pulls in).
# gc-dev is what the Boehm-linked build needs headers for.
RUN apk add --no-cache build-base git gc-dev

# The compiler this project targets: the official 0.5.3 release, built here.
ARG V_VERSION=0.5.3

WORKDIR /opt
RUN git clone --depth 1 --branch ${V_VERSION} https://github.com/vlang/v \
    && cd v && make \
    && ./v -version

ENV PATH=/opt/v:$PATH

# The prelude lives beside the binary. std_path() looks for lib/std.blip two
# levels up from the executable, so a binary in /usr/local/bin needs it in
# /usr/local/lib. Without it the image builds and then every program fails to
# load the standard library, which is the sort of thing that only shows up on
# someone else's machine.
COPY lib/std.blip /usr/local/lib/std.blip

COPY . /src
WORKDIR /src

RUN v -cc gcc -path 'vlib|@vlib' -o /usr/local/bin/blip main.v \
    && blip version

# /w is where a program gets mounted, so the image is runnable rather than
# something you have to enter to use.
WORKDIR /w

ENTRYPOINT ["blip"]
CMD ["--help"]
