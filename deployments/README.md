# Deployment records

`script/Deploy.s.sol` writes `<network>.json` here: `testnet.json` for Robinhood Chain testnet (46630) and `local.json` for a local dev chain (31337, not committed).

Each record holds the chain id, both registry addresses, the compiler settings, the keccak-256 hashes of the allowed algorithm ids and, from contracts version 2 on, the `contractsVersion` deployed. It records no block number: the creation receipts in `broadcast/Deploy.s.sol/<chainId>/run-<timestamp>.json` hold the real blocks (`run-latest.json` is a copy of the newest run).

## Testnet (46630), 2026-12-11: contracts version 2 (current)

This is the deployment `testnet.json` points at and the one `test_fork_recordedDeploymentIsTheGenesisRegistries` checks.

| Contract | Address | Source |
|---|---|---|
| `QIdentityKeyRegistry` | `0xF769BF98eF802CdB8A5D5ff4666B67C8187323fa` | [verified](https://explorer.testnet.chain.robinhood.com/address/0xF769BF98eF802CdB8A5D5ff4666B67C8187323fa?tab=contract) |
| `QProofRegistry` | `0x0863D053b8ee06b33c26F1329559a59bDAd6A6bb` | [verified](https://explorer.testnet.chain.robinhood.com/address/0x0863D053b8ee06b33c26F1329559a59bDAd6A6bb?tab=contract) |

Deployer `0x0E1ce3cfDe080bB4c616eD2820939404b700C0D3`, nonces 5 and 6, blocks 163455255 and 163455260. Creation receipts in `../broadcast/Deploy.s.sol/46630/run-1796924067012.json` (also `run-latest.json`).

## Testnet (46630), 2026-12-08: contracts version 1 (superseded)

Version 1 has the two issues listed under Version history in the top-level README. The contracts are immutable, so they stay live at these addresses, but nothing in this repository points at them any more. New integrations should use version 2.

| Contract | Address | Source |
|---|---|---|
| `QIdentityKeyRegistry` | `0x4831Ca754ddd299E916b600D47377ae2d90a4df0` | [verified](https://explorer.testnet.chain.robinhood.com/address/0x4831Ca754ddd299E916b600D47377ae2d90a4df0?tab=contract) |
| `QProofRegistry` | `0x278e5E1869dA081659f0c24eEE7ca7A5AdC8341a` | [verified](https://explorer.testnet.chain.robinhood.com/address/0x278e5E1869dA081659f0c24eEE7ca7A5AdC8341a?tab=contract) |

Deployer `0x0E1ce3cfDe080bB4c616eD2820939404b700C0D3`, nonces 0 and 1. Creation receipts in `../broadcast/Deploy.s.sol/46630/run-1796726292925.json`.
