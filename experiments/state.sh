# source me: atomic JSONL helpers from the autoresearch skill
write_jsonl_entry() {
    local entry="$1" jsonl_file="autoresearch.jsonl" temp_file="autoresearch.jsonl.tmp.$$"
    cat "$jsonl_file" > "$temp_file" 2>/dev/null || touch "$temp_file"
    echo "$entry" >> "$temp_file"
    if ! echo "$entry" | python3 -m json.tool >/dev/null 2>&1; then rm -f "$temp_file"; echo "WARNING: Invalid JSON entry, not writing" >&2; return 1; fi
    mv "$temp_file" "$jsonl_file"
    echo "Write verification: $(grep -c '"run":' "$jsonl_file") runs in JSONL" >&2
}
