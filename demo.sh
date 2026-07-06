#!/usr/bin/env bash
# Thin wrapper around script/Demo.s.sol (the token address is deterministic — CREATE2).
set -euo pipefail
cd "$(dirname "$0")"

run() { forge script script/Demo.s.sol --rpc-url "${RPC_URL:-http://127.0.0.1:8545}" --broadcast "$@"; }

case "${1:-}" in
    deploy)   run --sig 'deploy()' ;;
    delegate) run --sig 'delegate()' ;;
    mint)     run --sig 'mint(uint64)' "$2" ;;
    transfer) run --sig 'transfer(uint64)' "$2" ;;
    all)      run ;;
    *)
        echo "usage: ./demo.sh deploy | delegate | mint <amount> | transfer <amount> | all"
        exit 1
        ;;
esac
