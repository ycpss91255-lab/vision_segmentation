#!/bin/sh

b=$(git -C "$1" symbolic-ref -q --short HEAD 2>/dev/null || git -C "$1" rev-parse -q --short HEAD 2>/dev/null) || exit 0
printf %s "$b" | tr -c 'A-Za-z0-9_.-' '-' | sed 's/^[.-]*//' | cut -c1-100
