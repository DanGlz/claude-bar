#!/bin/bash
while IFS= read -r line; do
  case "$line" in
    *CRASH*) echo boom >&2; exit 3 ;;
  esac
  echo '{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"hi"}}}'
  echo '{"type":"result","is_error":false,"result":"hi"}'
done
