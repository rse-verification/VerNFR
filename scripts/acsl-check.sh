#!/usr/bin/env bash

# Exit on any error
set -e

ALL_ALLOWED="assert,loop-invariant,loop-assigns,loop-variant,lemma,predicate,logic-function,static-contracts"

# Function to show usage
usage() {
    echo "Usage: $0 --folder <path> --modname <module_name> [--allow-acsl <constructs>|all]"
    echo ""
    echo "By default, no ACSL constructs are allowed."
    echo "Use --allow-acsl all to allow all supported categories."
    echo "Supported categories: $ALL_ALLOWED"
    exit 1
}

normalize_allowed() {
    local input="$1"

    input="${input// /}"
    case "$input" in
        "")
            echo ""
            ;;
        all)
            echo "$ALL_ALLOWED"
            ;;
        *)
            echo "$input"
            ;;
    esac
}

# Parse arguments
while [[ $# -gt 0 ]]; do
    case "$1" in
        --modname)
            MODNAME="$2"
            shift 2
            ;;
        --folder)
            FOLDER="$2"
            shift 2
            ;;
        --allow-acsl)
            ALLOWED="$2"
            shift 2
            ;;
        *)
            echo "Unknown option: $1"
            usage
            ;;
    esac
done

# Check that all files are provided
if [ -z "$MODNAME" ] || [ -z "$FOLDER" ]; then
    echo "Error: Missing required parameters."
    usage
fi

H_FILE="$FOLDER/$MODNAME.h"
C_FILE="$FOLDER/$MODNAME.c"
ALLOWED="$(normalize_allowed "${ALLOWED:-}")"

# Verify that files exist
for f in "$C_FILE" "$H_FILE"; do
    if [ ! -f "$f" ]; then
        echo "Error: File not found - $f"
        exit 1
    fi
done

echo ""
echo "###########################################"
echo "Checking rule T12 (absence of ACSL annotations)"
if [ -n "$ALLOWED" ]; then
    echo "Allowed ACSL categories: $ALLOWED"
    frama-c -vernfr -nfr-no-acsl -keep-unused-functions "all" -nfr-acsl-allow "$ALLOWED" "$C_FILE" "$H_FILE"
else
    echo "Allowed ACSL categories: none"
    frama-c -vernfr -nfr-no-acsl -keep-unused-functions "all" "$C_FILE" "$H_FILE"
fi
echo "###########################################"
