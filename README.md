# Demo ERC-7984 token

A minimal [ERC-7984](https://eips.ethereum.org/EIPS/eip-7984) confidential fungible token for
local demos. The local FHEVM host stack comes from
[`zama-ai/forge-fhevm`](https://github.com/zama-ai/forge-fhevm).

[`src/ConfidentialToken.sol`](src/ConfidentialToken.sol) — OpenZeppelin `ERC7984` (encrypted
balances and transfer amounts, owner-only proof-based mint) + `ERC7984ObserverAccess`:
`setObserver(account, indexer)` grants the indexer standing ACL permission to decrypt that
account's balance and transfer amounts, re-granted on every transfer.

## Setup

With [Foundry](https://getfoundry.sh) installed:

```bash
forge soldeer install    # this repo's Solidity dependencies (incl. forge-fhevm, pinned)

# the runtime host stack: clone forge-fhevm next to this repo and install its dependencies
git clone https://github.com/zama-ai/forge-fhevm ../forge-fhevm
cd ../forge-fhevm && forge soldeer install
```

## Run

```bash
anvil                                    # terminal 1
cd ../forge-fhevm && ./deploy-local.sh   # terminal 2, once

./demo.sh all        # full scenario: deploy -> delegate -> mint 1000 -> transfer 400 -> verify

# or step by step (the token address is deterministic — CREATE2 with a fixed salt):
./demo.sh deploy
./demo.sh delegate
./demo.sh mint 1000
./demo.sh transfer 400
```

[`demo.sh`](demo.sh) is a thin wrapper over `forge script script/Demo.s.sol --sig ...`. See the
header of [`script/Demo.s.sol`](script/Demo.s.sol) for the raw invocations.
