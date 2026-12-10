# QLAYER contracts

The two on-chain registries of QLAYER, a post-quantum authentication and verifiable-service project for Robinhood Chain:

- **`QIdentityKeyRegistry`**: an EVM account (the controller) creates a QID and registers versioned hashes of its post-quantum public keys. Registering a new key revokes the previous one, and the key history is append-only.
- **`QProofRegistry`**: the controller anchors the commitment of a signed proof (QLP-001) under a QID and the key version that was active. Anchors are kept per identity: the same commitment under two QIDs is two independent records.

Both contracts have no admin, are not upgradeable, and hold no value. The algorithm allowlist is fixed at deployment: Cellframe DAP Dilithium (mode 1) and Falcon.

Every record carries two block numbers. `registeredBlock`, `revokedBlock` and `Anchor.blockNumber` are Solidity's `block.number`, which on Robinhood Chain (an Arbitrum Orbit chain) is the parent chain's block. `registeredArbBlock`, `revokedArbBlock` and `Anchor.arbBlockNumber` are the chain's own block, read from the ArbSys precompile; on a chain without that precompile they equal `block.number`. Order records by the chain's own block.

**The contracts do not verify post-quantum signatures or proof of key possession.** Signatures are checked off-chain by the QLAYER client. Anchoring a commitment records that the controller anchored it while a key was active, not that the signature is valid or the claim is true.

**Status:** not audited. Version 2, the current source, is deployed on Robinhood Chain testnet (46630), see `deployments/testnet.json`. Version 1 stays live at its old addresses (listed in `deployments/README.md`) but is superseded. Nothing is deployed on mainnet.

## Layout

```text
src/                     QIdentityKeyRegistry.sol, QProofRegistry.sol, ArbBlock.sol (solc 0.8.28, EVM shanghai, optimizer 200 runs)
script/Deploy.s.sol      deploys both registries, writes deployments/<network>.json
test/foundry/            unit, fuzz, invariant, deploy-script and testnet-fork tests (Foundry)
test/*.test.mjs          the same registries on an in-process EVM (solc-js + ganache)
deployments/             deployment records
```

## Build and test

Requires Node.js 20+ and Foundry 1.7.1 or later; CI runs the version pinned in `.github/workflows/test.yml`. `forge-std` is installed from npm.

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

The run writes `deployments/testnet.json` (with the `contractsVersion` it deployed) and `broadcast/Deploy.s.sol/46630/`. Commit both. To keep the key out of a file, use `--account <name>` (a `cast wallet` keystore) or `--ledger` instead of `--private-key`.

Verify the source on the testnet explorer (Blockscout, no API key). Addresses and algorithm hashes are in `deployments/testnet.json`:

```sh
# an array, so it expands to separate flags in bash and zsh alike
VERIFIER=(--chain-id 46630 --verifier blockscout --verifier-url https://explorer.testnet.chain.robinhood.com/api/)
forge verify-contract <identityKeyRegistry> src/QIdentityKeyRegistry.sol:QIdentityKeyRegistry "${VERIFIER[@]}" \
  --constructor-args "$(cast abi-encode "constructor(bytes32[])" "[<dilithiumHash>,<falconHash>]")"
forge verify-contract <proofRegistry> src/QProofRegistry.sol:QProofRegistry "${VERIFIER[@]}" \
  --constructor-args "$(cast abi-encode "constructor(address)" <identityKeyRegistry>)"
```

`--watch` reports `Unknown UID` on this explorer even when the submission succeeded; check the address page or `/api/v2/smart-contracts/<address>` instead.

## Version history

### Version 2 (current source, deployed on testnet 2026-12-11)

Fixes the two issues found in version 1. Both needed a new contract version: the ABI changed (`getAnchor(commitment, qid)`, `isAnchored`, the new block fields) and a version 2 deployment starts with empty state.

1. **A commitment could be taken first by another identity (C-F1).** Version 1 kept one anchor per commitment across all identities, so someone who learned a commitment before it was anchored could anchor it under an identity of their own, and the subject's own transaction reverted with `AlreadyAnchored`. Anchors are now keyed by `(qid, commitment)`: the same commitment under another identity is an independent record and cannot block or alter the subject's. Covered by `test_fixed_C_F1_anotherIdentityCannotTakeACommitmentFirst` and the invariant suite.
2. **`block.number` is the parent chain's block (C-F2).** Robinhood Chain is an Arbitrum Orbit chain, where Solidity `block.number` returns the parent chain's block, so a revocation and an anchor in the same parent block could not be ordered. Every record now also carries the chain's own block from `ArbSys(100).arbBlockNumber()` (`registeredArbBlock`, `revokedArbBlock`, `Anchor.arbBlockNumber`, see `src/ArbBlock.sol`). The call is a staticcall capped at 30,000 gas; if it fails or returns nothing (a local dev chain, or a fork on Foundry before 1.8, which shows the precompile as a single `INVALID` opcode), the field falls back to `block.number`. Foundry 1.8 and later answer `arbBlockNumber()` themselves on chain ids they know as Arbitrum, 46630 and 4663 included, which is why the Foundry unit suite runs on the local chain id (see `test/foundry/Base.t.sol`). Covered by `test_fixed_C_F2_sameParentBlockIsOrderedByTheChainsOwnBlock`.

### Version 1 (deployed on testnet 2026-12-08, superseded)

The two issues above are open in that deployment. The contracts are immutable, so it stays live at the addresses listed in `deployments/README.md`, but `deployments/testnet.json` and the fork tests now point at version 2.

## License

No license has been chosen yet (`SPDX-License-Identifier: UNLICENSED`). The source is published for review; all rights are reserved until a license is added.
