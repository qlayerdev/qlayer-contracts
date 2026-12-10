// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {RegistryTest, SettableArbSys} from "./Base.t.sol";
import {QIdentityKeyRegistry} from "../../src/QIdentityKeyRegistry.sol";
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
        QProofRegistry.Anchor memory a = proofs.getAnchor(C1, qid);
        assertEq(a.qid, qid);
        assertEq(a.keyVersion, 1);
        assertEq(a.blockNumber, 5_000);
        assertEq(a.arbBlockNumber, 5_000 + ARB_OFFSET, "the chain's own block comes from ArbSys");
        assertEq(a.submitter, alice);
        assertTrue(proofs.isAnchored(C1, qid));
    }

    /// Without the precompile (a local dev chain) or with a reverting stub in its place (one
    /// INVALID opcode, what a fork shows for it on Foundry before 1.8), the chain's own block
    /// is `block.number`.
    function test_anchorProof_fallsBackToBlockNumberWithoutArbSys() public {
        vm.roll(5_000);
        vm.etch(ARB_SYS, hex"");
        _anchor(alice, C1, qid, 1);
        assertEq(proofs.getAnchor(C1, qid).arbBlockNumber, 5_000, "no code at address 100");
        vm.etch(ARB_SYS, hex"fe");
        _anchor(alice, C2, qid, 1);
        assertEq(proofs.getAnchor(C2, qid).arbBlockNumber, 5_000, "reverting stub at address 100");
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
        assertEq(proofs.getAnchor(C1, qid).keyVersion, 2);
    }

    function test_anchorSurvivesLaterRevocationUnchanged() public {
        vm.roll(6_000);
        _anchor(alice, C1, qid, 1);
        vm.roll(6_500);
        vm.prank(alice);
        registry.revokeKey(qid, 1);
        QProofRegistry.Anchor memory a = proofs.getAnchor(C1, qid);
        assertEq(a.keyVersion, 1);
        assertEq(a.blockNumber, 6_000);
        assertEq(a.arbBlockNumber, 6_000 + ARB_OFFSET);
        // The history a verifier needs, on both clocks: registered before, revoked after.
        QIdentityKeyRegistry.Key memory k = registry.keyAt(qid, 1);
        assertLe(k.registeredBlock, a.blockNumber);
        assertGt(k.revokedBlock, a.blockNumber);
        assertLe(k.registeredArbBlock, a.arbBlockNumber);
        assertGt(k.revokedArbBlock, a.arbBlockNumber);
    }

    /// Finding C-F2, fixed in version 2. On Robinhood Chain `block.number` is the parent
    /// chain's block, so an anchor and a revocation in the same parent block could not be
    /// ordered from the records. The chain's own block orders them.
    function test_fixed_C_F2_sameParentBlockIsOrderedByTheChainsOwnBlock() public {
        vm.etch(ARB_SYS, type(SettableArbSys).runtimeCode);
        SettableArbSys(ARB_SYS).set(900);
        _anchor(alice, C1, qid, 1);
        SettableArbSys(ARB_SYS).set(901);
        vm.prank(alice);
        registry.revokeKey(qid, 1);

        QProofRegistry.Anchor memory a = proofs.getAnchor(C1, qid);
        QIdentityKeyRegistry.Key memory k = registry.keyAt(qid, 1);
        assertEq(a.blockNumber, k.revokedBlock, "block.number cannot tell them apart");
        assertEq(a.arbBlockNumber, 900);
        assertEq(k.revokedArbBlock, 901);
        assertLt(a.arbBlockNumber, k.revokedArbBlock, "the chain's own block can");
    }

    function test_getAnchor_unknownReverts() public {
        vm.expectRevert(QProofRegistry.NotAnchored.selector);
        proofs.getAnchor(C1, qid);
        assertFalse(proofs.isAnchored(C1, qid));
        _anchor(alice, C1, qid, 1);
        // The same commitment under another identity is another record, and absent here.
        bytes32 other = _identity(bob, keccak256("bob"));
        vm.expectRevert(QProofRegistry.NotAnchored.selector);
        proofs.getAnchor(C1, other);
        assertFalse(proofs.isAnchored(C1, other));
    }

    function test_failedAnchorLeavesNoRecord() public {
        vm.prank(bob);
        vm.expectRevert(QProofRegistry.NotController.selector);
        proofs.anchorProof(C1, qid, 1);
        vm.expectRevert(QProofRegistry.NotAnchored.selector);
        proofs.getAnchor(C1, qid);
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

    /// A commitment is scoped to the identity that anchors it: Bob anchoring it first under
    /// his own identity neither blocks Alice nor changes her record, and each identity still
    /// gets exactly one record per commitment.
    function testFuzz_anchorProof_identitiesDoNotShareCommitments(bytes32 commitment, uint64 laterBlocks) public {
        vm.assume(commitment != bytes32(0));
        bytes32 bobQid = _identity(bob, keccak256("bob"));
        _key(bob, bobQid, PK2);
        _anchor(bob, commitment, bobQid, 1);
        uint256 bobBlock = block.number;
        vm.roll(block.number + bound(laterBlocks, 1, 1_000_000));
        _anchor(alice, commitment, qid, 1);

        QProofRegistry.Anchor memory a = proofs.getAnchor(commitment, qid);
        assertEq(a.qid, qid);
        assertEq(a.submitter, alice);
        assertEq(a.blockNumber, block.number);
        QProofRegistry.Anchor memory b = proofs.getAnchor(commitment, bobQid);
        assertEq(b.qid, bobQid);
        assertEq(b.submitter, bob);
        assertEq(b.blockNumber, bobBlock);

        vm.prank(alice);
        vm.expectRevert(QProofRegistry.AlreadyAnchored.selector);
        proofs.anchorProof(commitment, qid, 1);
        vm.prank(bob);
        vm.expectRevert(QProofRegistry.AlreadyAnchored.selector);
        proofs.anchorProof(commitment, bobQid, 1);
    }

    /// Finding C-F1 (docs/DECISIONS.md, D-12), fixed in version 2. In version 1 commitments
    /// were unique across identities, so whoever learned a commitment before it was anchored
    /// could anchor it under an identity of their own; the subject's transaction then reverted
    /// and the only record named the wrong QID. Now the attacker only creates a record under
    /// their own QID, and the subject's anchor goes through.
    function test_fixed_C_F1_anotherIdentityCannotTakeACommitmentFirst() public {
        bytes32 attackerQid = _identity(bob, keccak256("attacker"));
        _key(bob, attackerQid, keccak256("any nonzero hash"));

        // Bob learns C1 before Alice has anchored it and anchors it himself.
        _anchor(bob, C1, attackerQid, 1);

        _anchor(alice, C1, qid, 1);
        QProofRegistry.Anchor memory a = proofs.getAnchor(C1, qid);
        assertEq(a.qid, qid, "the record under Alice's identity is Alice's");
        assertEq(a.submitter, alice);
        assertEq(proofs.getAnchor(C1, attackerQid).submitter, bob, "the attacker's record is only their own");
    }

    function test_noEtherCanBeSent() public {
        vm.deal(alice, 1 ether);
        vm.prank(alice);
        (bool ok,) = address(proofs).call{value: 1}("");
        assertFalse(ok);
        assertEq(address(proofs).balance, 0);
    }
}
