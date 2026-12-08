// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {RegistryTest} from "./Base.t.sol";
import {QProofRegistry} from "../../src/QProofRegistry.sol";

contract QProofRegistryTest is RegistryTest {
    event ProofAnchored(bytes32 indexed commitment, bytes32 indexed qid, uint64 keyVersion, address submitter);

    bytes32 internal constant C1 = keccak256("commitment 1");
    bytes32 internal constant C2 = keccak256("commitment 2");
    bytes32 internal constant PK1 = keccak256("public key 1");
    bytes32 internal constant PK2 = keccak256("public key 2");

    bytes32 internal qid;

    function setUp() public override {
        super.setUp();
        qid = _identity(alice, keccak256("salt"));
        _key(alice, qid, PK1);
    }

    function _anchor(address from, bytes32 commitment, bytes32 id, uint64 version) internal {
        vm.prank(from);
        proofs.anchorProof(commitment, id, version);
    }

    function test_registryAddressIsFixedAtDeployment() public view {
        assertEq(address(proofs.identities()), address(registry));
    }

    function test_anchorProof_recordsWhoWhenAndWhichKey() public {
        vm.roll(5_000);
        vm.expectEmit(true, true, false, true);
        emit ProofAnchored(C1, qid, 1, alice);
        _anchor(alice, C1, qid, 1);
        QProofRegistry.Anchor memory a = proofs.getAnchor(C1);
        assertEq(a.qid, qid);
        assertEq(a.keyVersion, 1);
        assertEq(a.blockNumber, 5_000);
        assertEq(a.submitter, alice);
    }

    function test_anchorProof_zeroCommitment() public {
        vm.prank(alice);
        vm.expectRevert(QProofRegistry.ZeroCommitment.selector);
        proofs.anchorProof(bytes32(0), qid, 1);
    }

    function test_anchorProof_duplicateReverts() public {
        _anchor(alice, C1, qid, 1);
        vm.prank(alice);
        vm.expectRevert(QProofRegistry.AlreadyAnchored.selector);
        proofs.anchorProof(C1, qid, 1);
    }

    function test_anchorProof_onlyTheController() public {
        vm.prank(bob);
        vm.expectRevert(QProofRegistry.NotController.selector);
        proofs.anchorProof(C1, qid, 1);
        // An identity that does not exist has no controller either.
        vm.prank(alice);
        vm.expectRevert(QProofRegistry.NotController.selector);
        proofs.anchorProof(C1, bytes32(uint256(99)), 1);
    }

    function test_anchorProof_keyMustBeActive() public {
        vm.startPrank(alice);
        vm.expectRevert(QProofRegistry.KeyNotActive.selector);
        proofs.anchorProof(C1, qid, 0);
        vm.expectRevert(QProofRegistry.KeyNotActive.selector);
        proofs.anchorProof(C1, qid, 2);
        registry.revokeKey(qid, 1);
        vm.expectRevert(QProofRegistry.KeyNotActive.selector);
        proofs.anchorProof(C1, qid, 1);
        vm.stopPrank();
    }

    function test_anchorProof_rotatedKeyCannotAuthorizeNewAnchors() public {
        _key(alice, qid, PK2);
        vm.prank(alice);
        vm.expectRevert(QProofRegistry.KeyNotActive.selector);
        proofs.anchorProof(C1, qid, 1);
        _anchor(alice, C1, qid, 2);
        assertEq(proofs.getAnchor(C1).keyVersion, 2);
    }

    function test_anchorSurvivesLaterRevocationUnchanged() public {
        vm.roll(6_000);
        _anchor(alice, C1, qid, 1);
        vm.roll(6_500);
        vm.prank(alice);
        registry.revokeKey(qid, 1);
        QProofRegistry.Anchor memory a = proofs.getAnchor(C1);
        assertEq(a.keyVersion, 1);
        assertEq(a.blockNumber, 6_000);
        // The history a verifier needs: the key was registered before and revoked after.
        assertLe(registry.keyAt(qid, 1).registeredBlock, a.blockNumber);
        assertGt(registry.keyAt(qid, 1).revokedBlock, a.blockNumber);
    }

    function test_getAnchor_unknownCommitmentReverts() public {
        vm.expectRevert(QProofRegistry.NotAnchored.selector);
        proofs.getAnchor(C1);
    }

    function test_failedAnchorLeavesNoRecord() public {
        vm.prank(bob);
        vm.expectRevert(QProofRegistry.NotController.selector);
        proofs.anchorProof(C1, qid, 1);
        vm.expectRevert(QProofRegistry.NotAnchored.selector);
        proofs.getAnchor(C1);
        _anchor(alice, C1, qid, 1);
    }

    function testFuzz_anchorProof_strangersNeverAnchorForAnIdentity(address caller, bytes32 commitment, uint64 version)
        public
    {
        vm.assume(caller != alice && commitment != bytes32(0));
        vm.prank(caller);
        vm.expectRevert(QProofRegistry.NotController.selector);
        proofs.anchorProof(commitment, qid, version);
    }

    function testFuzz_anchorProof_firstWriterIsKept(bytes32 commitment, uint64 laterBlocks) public {
        vm.assume(commitment != bytes32(0));
        _anchor(alice, commitment, qid, 1);
        uint256 anchoredAt = block.number;
        vm.roll(block.number + bound(laterBlocks, 1, 1_000_000));
        bytes32 bobQid = _identity(bob, keccak256("bob"));
        _key(bob, bobQid, PK2);
        vm.prank(bob);
        vm.expectRevert(QProofRegistry.AlreadyAnchored.selector);
        proofs.anchorProof(commitment, bobQid, 1);
        QProofRegistry.Anchor memory a = proofs.getAnchor(commitment);
        assertEq(a.qid, qid);
        assertEq(a.submitter, alice);
        assertEq(a.blockNumber, anchoredAt);
    }

    /// Known behaviour, recorded as a finding (C-F1 in docs/DECISIONS.md, D-12), not a feature.
    /// Commitments are unique across all identities. Whoever learns a commitment before it
    /// is anchored (a bundle shared early, the calldata of a failed anchoring transaction,
    /// the sequencer) can anchor it first under any identity with an active key. The
    /// subject's transaction then reverts and the only on-chain record names the wrong QID,
    /// so the proof can never show `anchored` for its real subject. Creating such an
    /// identity costs gas only.
    function test_knownIssue_C_F1_anotherIdentityCanTakeACommitmentFirst() public {
        bytes32 attackerQid = _identity(bob, keccak256("attacker"));
        _key(bob, attackerQid, keccak256("any nonzero hash"));

        // Bob learns C1 before Alice has anchored it and anchors it himself.
        _anchor(bob, C1, attackerQid, 1);

        vm.prank(alice);
        vm.expectRevert(QProofRegistry.AlreadyAnchored.selector);
        proofs.anchorProof(C1, qid, 1);

        QProofRegistry.Anchor memory a = proofs.getAnchor(C1);
        assertEq(a.qid, attackerQid, "the record names the attacker's identity");
        assertTrue(a.qid != qid);
    }

    function test_noEtherCanBeSent() public {
        vm.deal(alice, 1 ether);
        vm.prank(alice);
        (bool ok,) = address(proofs).call{value: 1}("");
        assertFalse(ok);
        assertEq(address(proofs).balance, 0);
    }
}
