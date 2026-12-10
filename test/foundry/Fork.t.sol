// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {Deploy} from "../../script/Deploy.s.sol";
import {QIdentityKeyRegistry} from "../../src/QIdentityKeyRegistry.sol";
import {QProofRegistry} from "../../src/QProofRegistry.sol";

/// Fork lane: runs only against a fork of Robinhood Chain testnet and is reported as
/// skipped everywhere else.
///
///   forge test --match-contract ForkTest --fork-url https://rpc.testnet.chain.robinhood.com
///
/// A fork executes locally on top of the real chain state; no transaction is sent.
contract ForkTest is Test {
    uint256 internal constant TESTNET_CHAIN_ID = 46630;
    string internal constant RECORD = "deployments/testnet.json";

    bytes32 internal constant DILITHIUM = keccak256("cellframe-dap/dilithium-mode1/sha3-256/dap-sign-v1");
    bytes32 internal constant FALCON = keccak256("cellframe-dap/falcon/sha3-256/dap-sign-v1");
    bytes32 internal constant SPHINCS = keccak256("cellframe-dap/sphincsplus");

    modifier onTestnetFork() {
        if (block.chainid != TESTNET_CHAIN_ID) {
            vm.skip(true, "not a fork of Robinhood Chain testnet (pass --fork-url)");
        }
        _;
    }

    /// The deployment script and the full identity -> key -> anchor -> revoke flow on top of
    /// real testnet state, including a second identity anchoring the same commitment.
    function test_fork_deployAndLifecycle() public onTestnetFork {
        Deploy script = new Deploy();
        assertEq(script.network(), "testnet");
        (QIdentityKeyRegistry registry, QProofRegistry proofs) = script.deploy();

        address alice = makeAddr("alice");
        address bob = makeAddr("bob");
        bytes32 salt = keccak256("fork");
        bytes32 commitment = keccak256("commitment");

        vm.startPrank(alice);
        bytes32 qid = registry.createIdentity(salt);
        assertEq(
            qid,
            keccak256(abi.encode(keccak256("QLAYER:QID:v1"), TESTNET_CHAIN_ID, alice, salt)),
            "QID binds chain 46630"
        );
        assertEq(registry.registerKey(qid, keccak256("public key"), DILITHIUM), 1);
        proofs.anchorProof(commitment, qid, 1);
        registry.revokeKey(qid, 1);
        vm.expectRevert(QProofRegistry.KeyNotActive.selector);
        proofs.anchorProof(keccak256("later"), qid, 1);
        vm.stopPrank();

        // Another identity anchoring the same commitment is an independent record (C-F1 fix).
        vm.startPrank(bob);
        bytes32 bobQid = registry.createIdentity(salt);
        assertEq(registry.registerKey(bobQid, keccak256("bob's key"), FALCON), 1);
        proofs.anchorProof(commitment, bobQid, 1);
        vm.stopPrank();

        QProofRegistry.Anchor memory a = proofs.getAnchor(commitment, qid);
        assertEq(a.qid, qid);
        assertEq(a.keyVersion, 1);
        assertEq(a.submitter, alice);
        assertEq(proofs.getAnchor(commitment, bobQid).submitter, bob);
        assertFalse(registry.isActive(qid, 1));
        // In a fork the ArbSys precompile shows as a single INVALID opcode, so the chain's own
        // block falls back to block.number here; on the live chain it is ArbSys.arbBlockNumber().
        assertGt(a.arbBlockNumber, 0);
        assertLe(a.arbBlockNumber, registry.keyAt(qid, 1).revokedArbBlock);
    }

    /// Once a testnet deployment is recorded (decision D-08), the addresses must hold the two
    /// registries of the current contract version, wired together, with exactly the Genesis
    /// allowlist.
    function test_fork_recordedDeploymentIsTheGenesisRegistries() public onTestnetFork {
        if (!vm.exists(RECORD)) {
            vm.skip(true, "deployments/testnet.json does not exist yet (decision D-08)");
        }
        string memory json = vm.readFile(RECORD);
        assertEq(vm.parseJsonUint(json, ".chainId"), TESTNET_CHAIN_ID);
        assertTrue(
            vm.keyExistsJson(json, ".contractsVersion"),
            "deployments/testnet.json predates contract version 2: redeploy with script/Deploy.s.sol"
        );
        assertEq(
            vm.parseJsonUint(json, ".contractsVersion"),
            new Deploy().CONTRACTS_VERSION(),
            "deployments/testnet.json records another contract version: redeploy with script/Deploy.s.sol"
        );
        address registry = vm.parseJsonAddress(json, ".identityKeyRegistry");
        address proofs = vm.parseJsonAddress(json, ".proofRegistry");
        assertGt(registry.code.length, 0, "no code at identityKeyRegistry");
        assertGt(proofs.code.length, 0, "no code at proofRegistry");
        assertEq(address(QProofRegistry(proofs).identities()), registry);
        assertTrue(QIdentityKeyRegistry(registry).algorithmAllowed(DILITHIUM));
        assertTrue(QIdentityKeyRegistry(registry).algorithmAllowed(FALCON));
        assertFalse(QIdentityKeyRegistry(registry).algorithmAllowed(SPHINCS));
        // The version 2 ABI is live: anchors are read per identity.
        assertFalse(QProofRegistry(proofs).isAnchored(keccak256("never anchored"), keccak256("no identity")));
    }
}
