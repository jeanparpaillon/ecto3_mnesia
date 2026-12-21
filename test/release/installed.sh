#!/bin/sh
# Installs a version of ecto3_mnesia from Hex as an application would, and
# runs examples/blog on it: its migrations, its tests and its rollback
# (docs/releasing.md §3.4). The release runs it once the version is
# published; so can the maintainer, during the hour in which a version can
# still be reverted.
#
#     test/release/installed.sh VERSION
#
# It installs `== VERSION`, then, for a version that is not a candidate,
# `~> <major>.<minor>`, what a user writes, which must find that version: a
# candidate is never found that way. Each in a copy of the example of its
# own, whose only adapter is the one from Hex. WAIT is how long to wait for
# the version to be on Hex, in seconds (600): the registry is served from
# caches, and may be late on what was just published.

set -eu

if [ $# -ne 1 ]; then
    echo "usage: $0 VERSION" >&2
    exit 2
fi

version=$1
limit=${WAIT:-600}
root=$(cd "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# The path dependency of the example, replaced: it must be there to be.
adapter='{:ecto3_mnesia, path: System.get_env("ADAPTER_PATH", "../..")},'

installed() {
    requirement=$1
    dir="$tmp/$(echo "$requirement" | tr -c 'a-z0-9.\n' '_')"

    mkdir -p "$dir"
    # The example of the commit, as it was tagged.
    git -C "$root" archive HEAD:examples/blog | tar -x -C "$dir"
    cd "$dir"
    grep -qF "$adapter" mix.exs
    sed "s|$adapter|{:ecto3_mnesia, \"$requirement\"},|" mix.exs > mix.exs.new
    mv mix.exs.new mix.exs
    grep -qF "{:ecto3_mnesia, \"$requirement\"}," mix.exs

    # Only fetching is tried again: a package that does not compile fails
    # at once, below.
    waited=0
    until mix deps.get > "$tmp/deps.get.log" 2>&1; do
        if [ "$waited" -ge "$limit" ]; then
            cat "$tmp/deps.get.log" >&2
            echo "ecto3_mnesia $requirement cannot be fetched after $waited seconds" >&2
            exit 1
        fi
        sleep 10
        waited=$((waited + 10))
    done

    mix compile --warnings-as-errors
    mix deps | tee "$tmp/deps.txt"
    grep -qF "* ecto3_mnesia $version (Hex package) (mix)" "$tmp/deps.txt"

    mix ecto.create
    mix ecto.migrate
    # In a VM started after the migrations, as in ci.yml.
    mix ecto.migrations | tee "$tmp/migrations.txt"
    if grep -qE '^\s+down\s' "$tmp/migrations.txt"; then exit 1; fi
    mix test
    mix ecto.rollback --all
    mix run scripts/rolled_back.exs

    echo "examples/blog runs on ecto3_mnesia $version, required as $requirement."
}

installed "== $version"

case $version in
    *-*) ;;
    *) installed "~> $(echo "$version" | cut -d. -f1,2)" ;;
esac
