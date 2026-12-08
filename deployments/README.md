# Deployment records

`script/Deploy.s.sol` writes `<network>.json` here: `testnet.json` for Robinhood Chain testnet (46630) and `local.json` for a local dev chain (31337, not committed).

Each record holds the chain id, both registry addresses, the compiler settings and the keccak-256 hashes of the allowed algorithm ids. It records no block number: the creation receipts in `broadcast/Deploy.s.sol/<chainId>/run-latest.json` hold the real blocks.

## Testnet (46630), 2026-12-08

| Contract | Address |
|---|---|
| `QIdentityKeyRegistry` | `0x4831Ca754ddd299E916b600D47377ae2d90a4df0` |
| `QProofRegistry` | `0x278e5E1869dA081659f0c24eEE7ca7A5AdC8341a` |

Deployer `0x0E1ce3cfDe080bB4c616eD2820939404b700C0D3`, nonces 0 and 1. Creation receipts in `../broadcast/Deploy.s.sol/46630/run-latest.json`.
