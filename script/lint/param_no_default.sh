#!/bin/sh

if [ "$#" -eq 0 ]; then
	echo "usage: $0 <dir>..." >&2
	exit 2
fi

for p in "$@"; do
	if [ ! -e "$p" ]; then
		echo "$0: no such path: $p" >&2
		exit 2
	fi
done

out=$(for p in "$@"; do
	find "$p" -type f -name '*.rs' -exec awk -f "$(dirname "$0")/param_no_default.awk" {} + || exit
done)
st=$?
if [ "$st" -ne 0 ]; then
	[ -n "$out" ] && printf '%s\n' "$out"
	echo "$0: scan failed (find/awk exit $st)" >&2
	exit 2
fi

if [ -n "$out" ]; then
	printf '%s\n' "$out"
	exit 1
fi
exit 0
