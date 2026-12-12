# syntax=docker/dockerfile:1

# blip on Nix.
#
# The toolchain comes from nixpkgs rather than a distro package manager, and
# the V compiler is the same stock 0.5.3 release as the Alpine and Debian
# images. Nix is the third image because it is the third way people get
# a C toolchain, not because the build is different.
#
# What Nix buys is exactness: gcc and its headers are the same on every run, so
# a failure here cannot be "an old Debian had a different glibc".
#
# The base is `nixos/nix:latest` rather than a version tag, because the tag the
# image was first written against (`nixos/nix:2.25`) does not exist upstream --
# the build failed on `load metadata` before reaching a single instruction, and
# a tag that predicts a future Nix is worse than `latest` that holds what is
# published now.

FROM nixos/nix:latest

# Evict the base image's git-minimal before installing full git.
#
# `nixos/nix` ships git-minimal in its default profile, and this image needs
# full `nixpkgs.git` (parity with the Alpine image, which installs git).
# Both provide bin/git, so installing on top dies with `error: Unable to
# build profile. There is a conflict for the following files` -- with SKEWED
# versions on the two sides, because the profile's git-minimal is pinned at
# the channel the base image was built from while `nix-channel --update`
# moves the requested git forward. Same-name reinstalls (curl below is also
# preinstalled) upgrade in place; only the different-name git/git-minimal
# pair collides, so only it needs evicting. The `if` keeps this a no-op on a
# git and gnumake are here because V is built from source on this image (see
# below), not downloaded. gnused and gnugrep are here because the V build's
# own tooling needs them and the base image does not ship them: `make` in the
# V source tree calls `cmd/tools/select_linux_tcc.sh` (the TCC
# host-compatibility probe), which uses `sed` to report a miss, and the
# bootstrap's `vc_compat.sh` uses `sed`/`grep` too. `vc_compat.sh` also
# filters the snapshot through `awk -f vc_compat.awk`; without it the filter
# dies, the compiler reads an empty stream, and the link fails with
# `undefined reference to 'main'`. Without gnused the build dies at
# `GNUmakefile: latest_tcc` with `sed: command not found` -- before
# V's system-compiler fallback (which Nix needs anyway: the prebuilt TCC
# bundle is glibc-linked and Nix has no /lib64 loader) ever gets a chance.
RUN nix-channel --update \
    && if nix-env -q | grep -q git-minimal; then nix-env -e 'git-minimal.*'; fi \
    && nix-env -iA \
        nixpkgs.gcc \
        nixpkgs.gnumake \
        nixpkgs.git \
        nixpkgs.curl \
        nixpkgs.unzip \
        nixpkgs.boehmgc \
        nixpkgs.gnused \
        nixpkgs.gnugrep \
        nixpkgs.gawk

# The nix profile directories are not on PATH for a fresh shell the way /usr/bin
# is. Without this `curl` is not found on the very first build command.
# /usr/local/bin is named explicitly too: the base image's PATH does not
# include it, so the `blip version` check after installing to
# /usr/local/bin dies with `blip: command not found` (exit 127) -- and the
# exec-form ENTRYPOINT below would fail the same way at container run time.
ENV PATH=/usr/local/bin:/nix/var/nix/profiles/default/bin:/root/.nix-profile/bin:$PATH

# The compiler comes from the official release tag, built from source on
# this image: the Nix store has no /lib64 loader for the glibc-linked
# archive binary, so the archive cannot run here. `git clone` the tag and
# `make` (which pulls the vc bootstrap itself) produce a native v, which is
# also the compiler that then builds blip below.
# The compiler this project targets: the official 0.5.3 release.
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

# Build blip against GC compiled from V's bundled sources.
#
# V links `-gc boehm` programs against `thirdparty/tcc/lib/libgc.a`, which
# only exists when the prebuilt TCC bundle was downloaded. On Nix the bundle
# is host-incompatible (glibc-linked, no /lib64 loader), so V correctly
# falls back to the system compiler -- but there is no bundled libgc.a, and
# the build dies with `Boehm GC library ... was not found` (the message
# itself prescribes this flag). The Alpine image never hits this because the
# musl TCC bundle downloads fine WITH its libgc.a; Debian uses the release
# archive, which ships it. So the flag lives here, on the one image that
# needs it, not in the shared build line.
RUN v -cc gcc -d use_bundled_libgc -path 'vlib|@vlib' -o /usr/local/bin/blip main.v \
    && blip version

# /w is where a program gets mounted, so the image is runnable rather than
# something you have to enter to use.
WORKDIR /w

ENTRYPOINT ["blip"]
CMD ["--help"]
