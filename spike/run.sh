#!/bin/zsh
# usage: run.sh MODE "prompt" [extra claude args]; starts server, runs claude, stops server
MODE=$1; PROMPT=$2; shift 2
cd /Users/user/PROJECTS/agent-huddle/spike
MODE=$MODE HOLD_SECONDS=${HOLD_SECONDS:-20} bun server.ts > out-$MODE.log 2>&1 &
SP=$!; sleep 1
cd sandbox
start=$(date +%s)
ECC_GATEGUARD=off claude -p "$PROMPT" --model haiku "$@" > ../claude-$MODE.out 2>&1
echo "claude exit=$? elapsed=$(( $(date +%s)-start ))s"
kill $SP
