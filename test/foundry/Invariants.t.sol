// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {console2} from "forge-std/console2.sol";
import {RegistryTest} from "./Base.t.sol";
import {QIdentityKeyRegistry} from "../../src/QIdentityKeyRegistry.sol";
import {QProofRegistry} from "../../src/QProofRegistry.sol";

/// Drives both registries with random sequences of valid and invalid calls and keeps an
/// independent model of what the state must be. Calls the model says must fail are made
/// under `expectRevert` with the exact error, so a call that wrongly succeeds (or fails
/// for another reason) fails the run. Blocks advance by 0 to 3 between calls, so several
/// actions often share a block.
contract RegistryHandler is Test {
    struct ModelKey {
        bytes32 pubKeyHash;
        bytes32 algorithm;
        uint64 registeredBlock;
        uint64 revokedBlock;
        uint64 registeredArbBlock;
        uint64 revokedArbBlock;
    }

    struct ModelAnchor {
        bytes32 qid;
        uint64 keyVersion;
        uint64 blockNumber;
        uint64 arbBlockNumber;
        address submitter;
    }

    struct AnchorKey {
        bytes32 qid;
        bytes32 commitment;
    }

    /// The mock ArbSys in Base.t.sol reports `block.number + ARB_OFFSET`.
    uint64 internal constant ARB_OFFSET = 1_000_000;

    QIdentityKeyRegistry internal immutable registry;
    QProofRegistry internal immutable proofs;
    address[] internal actors;
    bytes32[2] internal algorithms;

    bytes32[] public qids;
    mapping(bytes32 => address) public controller;
    mapping(bytes32 => uint64) public keyCount;
    mapping(bytes32 => uint64) public activeVersion;
    mapping(bytes32 => mapping(uint64 => ModelKey)) internal keys;
    AnchorKey[] public anchorKeys;
    mapping(bytes32 => mapping(bytes32 => ModelAnchor)) internal anchors; // qid => commitment

    uint256 public created;
    uint256 public registered;
    uint256 public revoked;
    uint256 public anchored;
    uint256 public refused;

    constructor(QIdentityKeyRegistry registry_, QProofRegistry proofs_, bytes32 dilithium, bytes32 falcon) {
        registry = registry_;
        proofs = proofs_;
        algorithms = [dilithium, falcon];
        for (uint256 i = 0; i < 4; i++) {
            actors.push(makeAddr(string.concat("actor-", vm.toString(i))));
        }
    }

    function qidCount() external view returns (uint256) {
        return qids.length;
    }

    function anchorCount() external view returns (uint256) {
        return anchorKeys.length;
    }

    function modelKey(bytes32 qid, uint64 version) external view returns (ModelKey memory) {
        return keys[qid][version];
    }

    function modelAnchor(bytes32 qid, bytes32 commitment) external view returns (ModelAnchor memory) {
        return anchors[qid][commitment];
    }

    function _arbBlock() internal view returns (uint64) {
        return uint64(block.number) + ARB_OFFSET;
    }

    function _advance(uint8 by) internal {
        vm.roll(block.number + (by % 4));
    }

    function _pick(uint256 seed) internal view returns (bytes32) {
        return qids[seed % qids.length];
    }

    // ---- actions

    function createIdentity(uint256 actorSeed, uint8 saltSeed, uint8 by) external {
        _advance(by);
        address actor = actors[actorSeed % actors.length];
        // Few salts per actor, so duplicates are common.
        bytes32 salt = bytes32(uint256(saltSeed % 6));
        bytes32 qid = registry.qidFor(actor, salt);
        vm.prank(actor);
        if (controller[qid] != address(0)) {
            vm.expectRevert(QIdentityKeyRegistry.IdentityExists.selector);
            registry.createIdentity(salt);
            refused++;
            return;
        }
        assertEq(registry.createIdentity(salt), qid);
        controller[qid] = actor;
        qids.push(qid);
        created++;
    }

    function registerKey(uint256 idSeed, bytes32 pubKeyHash, uint256 algSeed, uint8 by) external {
        if (qids.length == 0) return;
        _advance(by);
        bytes32 qid = _pick(idSeed);
        bytes32 algorithm = algorithms[algSeed % 2];
        vm.prank(controller[qid]);
        if (pubKeyHash == bytes32(0)) {
            vm.expectRevert(QIdentityKeyRegistry.ZeroKeyHash.selector);
            registry.registerKey(qid, pubKeyHash, algorithm);
            refused++;
            return;
        }
        uint64 version = registry.registerKey(qid, pubKeyHash, algorithm);
        assertEq(version, keyCount[qid] + 1, "versions are consecutive");
        uint64 previous = activeVersion[qid];
        if (previous != 0) {
            keys[qid][previous].revokedBlock = uint64(block.number);
            keys[qid][previous].revokedArbBlock = _arbBlock();
        }
        keys[qid][version] = ModelKey(pubKeyHash, algorithm, uint64(block.number), 0, _arbBlock(), 0);
        keyCount[qid] = version;
        activeVersion[qid] = version;
        registered++;
    }

    function registerKeyWithForbiddenAlgorithm(uint256 idSeed, bytes32 pubKeyHash, bytes32 algorithm) external {
        if (qids.length == 0 || pubKeyHash == bytes32(0)) return;
        if (algorithm == algorithms[0] || algorithm == algorithms[1]) return;
        bytes32 qid = _pick(idSeed);
        vm.prank(controller[qid]);
        vm.expectRevert(QIdentityKeyRegistry.AlgorithmNotAllowed.selector);
        registry.registerKey(qid, pubKeyHash, algorithm);
        refused++;
    }

    function revokeKey(uint256 idSeed, uint64 versionSeed, uint8 by) external {
        if (qids.length == 0) return;
        _advance(by);
        bytes32 qid = _pick(idSeed);
        uint64 version = uint64(bound(versionSeed, 0, uint256(keyCount[qid]) + 1));
        vm.prank(controller[qid]);
        if (version == 0 || version > keyCount[qid]) {
            vm.expectRevert(QIdentityKeyRegistry.UnknownKeyVersion.selector);
            registry.revokeKey(qid, version);
            refused++;
            return;
        }
        if (keys[qid][version].revokedBlock != 0) {
            vm.expectRevert(QIdentityKeyRegistry.AlreadyRevoked.selector);
            registry.revokeKey(qid, version);
            refused++;
            return;
        }
        registry.revokeKey(qid, version);
        keys[qid][version].revokedBlock = uint64(block.number);
        keys[qid][version].revokedArbBlock = _arbBlock();
        if (activeVersion[qid] == version) activeVersion[qid] = 0;
        revoked++;
    }

    function anchorProof(uint256 idSeed, uint8 commitmentSeed, uint64 versionSeed, uint8 by) external {
        if (qids.length == 0) return;
        _advance(by);
        bytes32 qid = _pick(idSeed);
        // A small commitment space, so collisions with existing anchors are common, both
        // under the same identity (refused) and under another one (an independent record).
        bytes32 commitment = bytes32(uint256(commitmentSeed % 48));
        // Half the time the active version (if any), otherwise any version including bad ones.
        uint64 version =
            versionSeed % 2 == 0 ? activeVersion[qid] : uint64(bound(versionSeed, 0, uint256(keyCount[qid]) + 1));
        vm.prank(controller[qid]);
        if (commitment == bytes32(0)) {
            vm.expectRevert(QProofRegistry.ZeroCommitment.selector);
        } else if (anchors[qid][commitment].blockNumber != 0) {
            vm.expectRevert(QProofRegistry.AlreadyAnchored.selector);
        } else if (version == 0 || version != activeVersion[qid]) {
            vm.expectRevert(QProofRegistry.KeyNotActive.selector);
        } else {
            proofs.anchorProof(commitment, qid, version);
            anchors[qid][commitment] = ModelAnchor(qid, version, uint64(block.number), _arbBlock(), controller[qid]);
            anchorKeys.push(AnchorKey(qid, commitment));
            anchored++;
            return;
        }
        proofs.anchorProof(commitment, qid, version);
        refused++;
    }

    /// Anyone who is not the controller is refused everywhere, whatever else is true.
    function strangerIsRefused(uint256 idSeed, address stranger, uint8 action, bytes32 word) external {
        if (qids.length == 0) return;
        bytes32 qid = _pick(idSeed);
        if (stranger == controller[qid]) return;
        vm.prank(stranger);
        if (action % 3 == 0) {
            vm.expectRevert(QIdentityKeyRegistry.NotController.selector);
            registry.registerKey(qid, word | bytes32(uint256(1)), algorithms[0]);
        } else if (action % 3 == 1) {
            vm.expectRevert(QIdentityKeyRegistry.NotController.selector);
            registry.revokeKey(qid, activeVersion[qid]);
        } else {
            bytes32 commitment = keccak256(abi.encode("unused commitment", word));
            vm.expectRevert(QProofRegistry.NotController.selector);
            proofs.anchorProof(commitment, qid, activeVersion[qid]);
        }
        refused++;
    }
}

contract RegistryInvariants is RegistryTest {
    RegistryHandler internal handler;

    function setUp() public override {
        super.setUp();
        handler = new RegistryHandler(registry, proofs, DILITHIUM, FALCON);
        targetContract(address(handler));
    }

    /// Controller, key count and active version always equal the model; the controller of
    /// an identity never changes; the active version is none or the newest.
    function invariant_identitiesMatchTheModel() public view {
        for (uint256 i = 0; i < handler.qidCount(); i++) {
            bytes32 qid = handler.qids(i);
            (address controller, uint64 keyCount, uint64 active) = registry.identity(qid);
            assertEq(controller, handler.controller(qid));
            assertEq(registry.controllerOf(qid), controller);
            assertTrue(controller != address(0));
            assertEq(keyCount, handler.keyCount(qid));
            assertEq(active, handler.activeVersion(qid));
            assertTrue(active == 0 || active == keyCount, "only the newest key can be active");
        }
    }

    /// Key history is append-only: every version ever registered still reads back exactly
    /// as registered, a revocation block never changes once set, and at most one version
    /// per identity is active.
    function invariant_keyHistoryIsAppendOnly() public view {
        for (uint256 i = 0; i < handler.qidCount(); i++) {
            bytes32 qid = handler.qids(i);
            uint64 count = handler.keyCount(qid);
            uint256 activeKeys;
            uint64 previousRegistered;
            for (uint64 v = 1; v <= count; v++) {
                QIdentityKeyRegistry.Key memory k = registry.keyAt(qid, v);
                RegistryHandler.ModelKey memory m = handler.modelKey(qid, v);
                assertEq(k.pubKeyHash, m.pubKeyHash);
                assertEq(k.algorithm, m.algorithm);
                assertEq(k.registeredBlock, m.registeredBlock);
                assertEq(k.revokedBlock, m.revokedBlock);
                assertEq(k.registeredArbBlock, m.registeredArbBlock);
                assertEq(k.revokedArbBlock, m.revokedArbBlock);
                assertEq(k.revokedArbBlock == 0, k.revokedBlock == 0, "both clocks agree on whether it is revoked");
                assertTrue(k.revokedArbBlock == 0 || k.revokedArbBlock >= k.registeredArbBlock);
                assertTrue(k.pubKeyHash != bytes32(0));
                assertTrue(registry.algorithmAllowed(k.algorithm));
                assertGe(k.registeredBlock, previousRegistered, "versions are registered in order");
                assertTrue(k.revokedBlock == 0 || k.revokedBlock >= k.registeredBlock);
                previousRegistered = k.registeredBlock;
                bool active = registry.isActive(qid, v);
                assertEq(active, k.revokedBlock == 0);
                assertEq(active, v == handler.activeVersion(qid));
                if (active) activeKeys++;
            }
            assertLe(activeKeys, 1);
            assertFalse(registry.isActive(qid, 0));
            assertFalse(registry.isActive(qid, count + 1));
        }
    }

    /// Anchors never change, were made by the identity's controller, name a key that was
    /// registered at or before the anchor block and not revoked before it (on both clocks),
    /// and belong to one identity only.
    function invariant_anchorsAreImmutableAndWereAuthorized() public view {
        uint256 qidCount = handler.qidCount();
        for (uint256 i = 0; i < handler.anchorCount(); i++) {
            (bytes32 qid, bytes32 commitment) = handler.anchorKeys(i);
            assertTrue(proofs.isAnchored(commitment, qid));
            QProofRegistry.Anchor memory a = proofs.getAnchor(commitment, qid);
            RegistryHandler.ModelAnchor memory m = handler.modelAnchor(qid, commitment);
            assertEq(a.qid, qid);
            assertEq(a.qid, m.qid);
            assertEq(a.keyVersion, m.keyVersion);
            assertEq(a.blockNumber, m.blockNumber);
            assertEq(a.arbBlockNumber, m.arbBlockNumber);
            assertEq(a.submitter, m.submitter);
            assertEq(a.submitter, registry.controllerOf(a.qid));
            QIdentityKeyRegistry.Key memory k = registry.keyAt(a.qid, a.keyVersion);
            assertLe(k.registeredBlock, a.blockNumber);
            assertTrue(k.revokedBlock == 0 || k.revokedBlock >= a.blockNumber);
            assertLe(k.registeredArbBlock, a.arbBlockNumber);
            assertTrue(k.revokedArbBlock == 0 || k.revokedArbBlock >= a.arbBlockNumber);
            // The same commitment under a neighbouring identity exists only if that identity anchored it.
            bytes32 other = handler.qids((i + 1) % qidCount);
            if (other != qid && handler.modelAnchor(other, commitment).blockNumber == 0) {
                assertFalse(proofs.isAnchored(commitment, other), "an anchor leaked to another identity");
            }
        }
    }

    function invariant_registriesHoldNoEther() public view {
        assertEq(address(registry).balance, 0);
        assertEq(address(proofs).balance, 0);
    }

    /// Prints how much of each action a run exercised (shown with `forge test -vv`).
    function afterInvariant() public view {
        console2.log("identities / keys / revocations", handler.created(), handler.registered(), handler.revoked());
        console2.log("anchors / refused calls", handler.anchored(), handler.refused());
    }
}
