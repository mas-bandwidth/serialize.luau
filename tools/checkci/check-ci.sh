#!/bin/sh
# tools/checkci/check-ci.sh -- TEST TestCheckCI (DESIGN.md, (i) THE RUNNER and
# "The vendored standard").
#
# Reads .github/workflows/ci.yml, the Makefile and DESIGN.md only; no network.
# It fails, naming the line, when ci.yml spells an interpreter URL or sha256 or
# a corpus pin (both pins live once, in the Makefile), when the workflow does
# not run `make dist-luau`, `make test` and `make controls`, when a job
# runs on anything but the pinned GitHub image, or when the Makefile's corpus pin differs from DESIGN.md's. Its controls are scratch copies of ci.yml, one
# with a pasted sha256 and one on a self-hosted runner: each must fail its scan,
# or this test fails.
set -u

root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
ci="$root/.github/workflows/ci.yml"
design="$root/DESIGN.md"
makefile="$root/Makefile"
tmpbase=${TMPDIR:-${RUNNER_TEMP:-/tmp}}

bad=0
fail() {
	printf '%s\n' "$*"
	bad=1
}

# scan_pin FILE prints every non-comment line that spells the interpreter pin
# (its URL, its archive name, or any 64-digit hex sha256), prefixed FILE:LINE.
scan_pin() {
	f=$1
	grep -nE 'luau-lang/luau|luau-ubuntu\.zip|[0-9A-Fa-f]{64}' "$f" |
		grep -vE '^[0-9]+:[[:space:]]*#' |
		sed "s|^|$f:|"
}

# runs_make NAME is true when a non-comment ci.yml line invokes `make NAME`.
runs_make() {
	grep -nE "make[[:space:]]+$1([[:space:]]|$)" "$ci" |
		grep -vE '^[0-9]+:[[:space:]]*#' >/dev/null
}

# runner_gap FILE prints a line for every job of FILE that does not run on
# ubuntu-24.04. The repository is public, and self-hosted runners take no job
# from a public repository: a job that names one waits until GitHub cancels it.
runner_gap() {
	grep -qE '^[[:space:]]*runs-on:' "$1" || printf '%s:1: no job declares runs-on\n' "$1"
	grep -nE '^[[:space:]]*runs-on:' "$1" |
		grep -vE '^[0-9]+:[[:space:]]*runs-on:[[:space:]]*ubuntu-24\.04[[:space:]]*$' |
		sed "s|^|$1:|; s|\$| (every job runs on ubuntu-24.04)|"
}

# a_ref LINE extracts the corpus pin from a FILE:LINE record: the first vX.Y.Z
# tag or 40-digit commit sha after the line-number prefix, or empty.
a_ref() {
	printf '%s\n' "$1" | sed 's/^[0-9]*://' | grep -oE 'v[0-9]+\.[0-9]+\.[0-9]+|[0-9a-f]{40}' | head -1
}

printf 'RUN TestCheckCI\n'

if [ ! -f "$ci" ]; then
	fail "$ci: ci.yml is missing"
else
	while IFS= read -r spelled; do
		[ -n "$spelled" ] && fail "$spelled: the interpreter pin is spelled in ci.yml; it belongs only in the Makefile"
	done <<EOF
$(scan_pin "$ci")
EOF

	for wf in "$root"/.github/workflows/*.yml; do
		gap=$(runner_gap "$wf")
		[ -n "$gap" ] && fail "$gap"
	done

	for target in dist-luau test controls; do
		runs_make "$target" || fail "$ci: ci.yml does not run 'make $target'"
	done

	pin_line=$(grep -nE '^SERIALIZE_REF[[:space:]]*:=' "$makefile" | head -1)
	pin_ref=$(a_ref "$pin_line")
	design_line=$(grep -nE 'VERBATIM from mas-bandwidth/serialize at (tag|commit)' "$design" | head -1)
	design_ref=$(a_ref "$design_line")
	case "$pin_ref" in
	'')
		fail "$makefile: the Makefile does not name a SERIALIZE_REF corpus pin" ;;
	*)
		if [ "$pin_ref" != "$design_ref" ]; then
			fail "$makefile:$pin_line: corpus pin $pin_ref differs from DESIGN.md:$design_line corpus pin ${design_ref:-none}"
		fi ;;
	esac
	spelled_ref=$(grep -nE '^[[:space:]]*SERIALIZE_REF:' "$ci" | head -1)
	[ -n "$spelled_ref" ] && fail "$ci:$spelled_ref: the corpus pin is spelled in ci.yml; it belongs only in the Makefile"

	# The control: the same scan over a scratch copy that pastes a sha256 must
	# fail. A scan that cannot catch that copy proves nothing about ci.yml.
	ctl=$(mktemp -d "$tmpbase/checkci.XXXXXX") || fail "control: cannot make a scratch directory under $tmpbase"
	if [ -n "${ctl:-}" ]; then
		cp "$ci" "$ctl/ci.yml"
		printf '      - run: echo 134dc762ad26232af83e43f98dec03ff6030dd3a4452f9408b9d50ccea025503\n' >>"$ctl/ci.yml"
		ctl_out=$(scan_pin "$ctl/ci.yml")
		if [ -n "$ctl_out" ]; then
			printf 'control: the scratch ci.yml fails as required:\n%s\n' "$ctl_out"
		else
			fail "control: a scratch ci.yml with a pasted sha256 passed the pin scan; it must fail"
		fi
		sed 's|runs-on: ubuntu-24\.04|runs-on: [self-hosted, Linux, X64]|' "$ci" >"$ctl/ci-self-hosted.yml"
		runner_out=$(runner_gap "$ctl/ci-self-hosted.yml")
		if [ -n "$runner_out" ]; then
			printf 'control: the scratch ci.yml on a self-hosted runner fails as required:\n%s\n' "$runner_out"
		else
			fail "control: a scratch ci.yml on a self-hosted runner passed the runner scan; it must fail"
		fi
		rm -r "$ctl"
	fi
fi

if [ "$bad" -ne 0 ]; then
	printf -- '--- FAIL TestCheckCI\n'
	exit 1
fi
printf -- '--- PASS TestCheckCI\n'
