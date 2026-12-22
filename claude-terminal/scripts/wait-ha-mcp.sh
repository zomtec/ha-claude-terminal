#!/bin/bash
# Claude tries an MCP server only for a few seconds, so give ha-mcp time to
# start. Runs in the terminal, not on the boot path.
trap 'exit 0' INT

up() { curl -s -o /dev/null --max-time 2 http://127.0.0.1:9584/up; }

up && exit 0
echo "Waiting for ha-mcp to start (Ctrl+C to skip)..."
deadline=$((SECONDS + 90))
until up || [ "$SECONDS" -ge "$deadline" ]; do
    sleep 1
done
