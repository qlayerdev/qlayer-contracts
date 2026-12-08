# QLAYER contracts

The two on-chain registries of QLAYER, a post-quantum authentication and verifiable-service project for Robinhood Chain:

- **`QIdentityKeyRegistry`**: an EVM account (the controller) creates a QID and registers versioned hashes of its post-quantum public keys. Registering a new key revokes the previous one, and the key history is append-only.
- **`QProofRegistry`**: the controller anchors the commitment of a signed proof (QLP-001) under a QID and the key version that was active.

Both contracts have no admin, are not upgradeable, and hold no value. The algorithm allowlist is fixed at deployment: Cellframe DAP Dilithium (mode 1) and Falcon.

**The contracts do not verify post-quantum signatures or proof of key possession.** Signatures are checked off-chain by the QLAYER client. Anchoring a commitment records that the controller anchored it while a key was active, not that the signature is valid or the claim is true.

**Status:** not audited. Deployed on Robinhood Chain testnet (46630) on 2026-12-08; see `deployments/testnet.json`. Not deployed on mainnet.

## Layout

```text
src/                     QIdentityKeyRegistry.sol, QProofRegistry.sol (solc 0.8.28, EVM shanghai, optimizer 200 runs)
script/Deploy.s.sol      deploys both registries, writes deployments/<network>.json
test/foundry/            unit, fuzz, invariant, deploy-script and testnet-fork tests (Foundry)
test/*.test.mjs          the same registries on an in-process EVM (solc-js + ganache)
deployments/             deployment records
```

## Build and test

Requires Node.js 20+ and Foundry 1.7+. `forge-std` is installed from npm.

```sh
npm ci
npm test            # solc-js + ganache lane
forge test          # unit, fuzz, invariant and deploy-script tests; the fork tests skip off-fork
npm run test:fork   # the same flows on a fork of Robinhood Chain testnet; sends nothing
```

## Deploy

`script/Deploy.s.sol` refuses every chain except Robinhood Chain testnet (46630) and a local dev chain (31337). In particular, it refuses mainnet 4663.

```sh
cp .env.example .env      # set PRIVATE_KEY to a funded testnet key; .env is git-ignored
set -a; source .env; set +a
cast chain-id --rpc-url "$TESTNET_RPC_URL"   # must print 46630
forge script script/Deploy.s.sol --rpc-url "$TESTNET_RPC_URL" --private-key "$PRIVATE_KEY" --broadcast
```

The run writes `deployments/testnet.json` and `broadcast/Deploy.s.sol/46630/`. Commit both. To keep the key out of a file, use `--account <name>` (a `cast wallet` keystore) or `--ledger` instead of `--private-key`.

## Known issues

These are open and not fixed in the current source. A fix needs a new contract version.

1. **A commitment can be taken first by another identity.** `QProofRegistry` keeps one anchor per commitment across all identities. Someone who learns a commitment before it is anchored can anchor it first under an identity of their own, at the cost of gas. This can be a bundle shared before anchoring or the calldata of a failed transaction. The subject's own transaction then reverts with `AlreadyAnchored`, and that proof can never show as anchored under the right QID. This blocks a proof; it cannot forge one. Reproduced by `test_knownIssue_C_F1_anotherIdentityCanTakeACommitmentFirst`. Proposed fix: key anchors by `(commitment, qid)`.
2. **`block.number` is the parent chain's block.** Robinhood Chain is an Arbitrum Orbit chain, where Solidity `block.number` returns the parent chain's block number. So `registeredBlock`, `revokedBlock` and `Anchor.blockNumber` cannot be compared with the chain's own block numbers, and cannot order a revocation against an anchor made within the same parent block. Enforcement is not affected, because `anchorProof` checks the key's live state. Off-chain readers should order events by log position (L2 block, log index). Proposed fix: also record `ArbSys(100).arbBlockNumber()`.

## License

No license has been chosen yet (`SPDX-License-Identifier: UNLICENSED`). The source is published for review; all rights are reserved until a license is added.
