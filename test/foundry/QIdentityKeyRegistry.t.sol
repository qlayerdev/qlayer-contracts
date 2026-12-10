// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {RegistryTest} from "./Base.t.sol";
import {QIdentityKeyRegistry} from "../../src/QIdentityKeyRegistry.sol";

contract QIdentityKeyRegistryTest is RegistryTest {
    event AlgorithmAllowed(bytes32 indexed algorithm);
    event IdentityCreated(bytes32 indexed qid, address indexed controller, bytes32 salt);
    event KeyRegistered(bytes32 indexed qid, uint64 indexed version, bytes32 pubKeyHash, bytes32 algorithm);
    event KeyRevoked(bytes32 indexed qid, uint64 indexed version);

    bytes32 internal constant SALT = keccak256("salt-1");
    bytes32 internal constant PK1 = keccak256("public key 1");
    bytes32 internal constant PK2 = keccak256("public key 2");

    // ---- constructor / allowlist

    function test_constructor_recordsTheAllowlistAndEmits() public {
        bytes32[] memory allowed = new bytes32[](2);
        allowed[0] = DILITHIUM;
        allowed[1] = FALCON;
        vm.expectEmit(true, false, false, true);
        emit AlgorithmAllowed(DILITHIUM);
        vm.expectEmit(true, false, false, true);
        emit AlgorithmAllowed(FALCON);
        QIdentityKeyRegistry r = new QIdentityKeyRegistry(allowed);
        assertTrue(r.algorithmAllowed(DILITHIUM));
        assertTrue(r.algorithmAllowed(FALCON));
        assertFalse(r.algorithmAllowed(SPHINCS));
        assertFalse(r.algorithmAllowed(bytes32(0)));
    }

    function test_domainConstant() public view {
        assertEq(registry.QID_DOMAIN(), keccak256("QLAYER:QID:v1"));
    }

    // ---- qid derivation

    function test_qidFor_matchesTheDocumentedFormula() public {
        bytes32 expected = keccak256(abi.encode(keccak256("QLAYER:QID:v1"), block.chainid, alice, SALT));
        assertEq(registry.qidFor(alice, SALT), expected, "on the local chain id");
        vm.chainId(TESTNET_CHAIN_ID);
        expected = keccak256(abi.encode(keccak256("QLAYER:QID:v1"), TESTNET_CHAIN_ID, alice, SALT));
        assertEq(registry.qidFor(alice, SALT), expected, "on the Robinhood testnet chain id");
    }

    function test_qidFor_isScopedToTheChain() public {
        bytes32 onLocal = registry.qidFor(alice, SALT);
        vm.chainId(TESTNET_CHAIN_ID);
        bytes32 onTestnet = registry.qidFor(alice, SALT);
        vm.chainId(MAINNET_CHAIN_ID);
        bytes32 onMainnet = registry.qidFor(alice, SALT);
        assertTrue(onLocal != onTestnet, "local vs testnet");
        assertTrue(onTestnet != onMainnet, "testnet vs mainnet");
        assertTrue(onLocal != onMainnet, "local vs mainnet");
    }

    function testFuzz_qidFor_distinctInputsGiveDistinctIds(address a, address b, bytes32 s1, bytes32 s2) public view {
        vm.assume(a != b || s1 != s2);
        assertTrue(registry.qidFor(a, s1) != registry.qidFor(b, s2));
    }

    // ---- createIdentity

    function test_createIdentity_bindsTheSenderAsController() public {
        bytes32 expected = registry.qidFor(alice, SALT);
        vm.expectEmit(true, true, false, true);
        emit IdentityCreated(expected, alice, SALT);
        bytes32 qid = _identity(alice, SALT);
        assertEq(qid, expected);
        (address controller, uint64 keyCount, uint64 active) = registry.identity(qid);
        assertEq(controller, alice);
        assertEq(keyCount, 0);
        assertEq(active, 0);
        assertEq(registry.controllerOf(qid), alice);
    }

    function test_createIdentity_duplicateReverts() public {
        _identity(alice, SALT);
        vm.prank(alice);
        vm.expectRevert(QIdentityKeyRegistry.IdentityExists.selector);
        registry.createIdentity(SALT);
    }

    function test_createIdentity_sameSaltDifferentControllerIsAnotherIdentity() public {
        bytes32 a = _identity(alice, SALT);
        bytes32 b = _identity(bob, SALT);
        assertTrue(a != b);
        assertEq(registry.controllerOf(b), bob);
    }

    function test_unknownIdentityReadsAsEmpty() public view {
        (address controller, uint64 keyCount, uint64 active) = registry.identity(bytes32(uint256(1)));
        assertEq(controller, address(0));
        assertEq(keyCount, 0);
        assertEq(active, 0);
    }

    // ---- registerKey

    function test_registerKey_firstKeyIsVersionOneAndActive() public {
        bytes32 qid = _identity(alice, SALT);
        vm.roll(1_234);
        vm.expectEmit(true, true, false, true);
        emit KeyRegistered(qid, 1, PK1, FALCON);
        vm.prank(alice);
        uint64 v = registry.registerKey(qid, PK1, FALCON);
        assertEq(v, 1);
        QIdentityKeyRegistry.Key memory k = registry.keyAt(qid, 1);
        assertEq(k.pubKeyHash, PK1);
        assertEq(k.algorithm, FALCON);
        assertEq(k.registeredBlock, 1_234);
        assertEq(k.revokedBlock, 0);
        assertEq(k.registeredArbBlock, 1_234 + ARB_OFFSET, "the chain's own block comes from ArbSys");
        assertEq(k.revokedArbBlock, 0);
        assertTrue(registry.isActive(qid, 1));
        (, uint64 keyCount, uint64 active) = registry.identity(qid);
        assertEq(keyCount, 1);
        assertEq(active, 1);
    }

    function test_registerKey_rotationRevokesThePreviousKeyAndKeepsHistory() public {
        bytes32 qid = _identity(alice, SALT);
        vm.roll(2_000);
        _key(alice, qid, PK1);
        vm.roll(2_500);
        vm.expectEmit(true, true, false, true);
        emit KeyRevoked(qid, 1);
        vm.expectEmit(true, true, false, true);
        emit KeyRegistered(qid, 2, PK2, DILITHIUM);
        uint64 v = _key(alice, qid, PK2);
        assertEq(v, 2);

        QIdentityKeyRegistry.Key memory old = registry.keyAt(qid, 1);
        assertEq(old.pubKeyHash, PK1, "history is not rewritten");
        assertEq(old.registeredBlock, 2_000);
        assertEq(old.revokedBlock, 2_500);
        assertEq(old.registeredArbBlock, 2_000 + ARB_OFFSET);
        assertEq(old.revokedArbBlock, 2_500 + ARB_OFFSET);
        assertEq(registry.keyAt(qid, 2).revokedArbBlock, 0);
        assertFalse(registry.isActive(qid, 1));
        assertTrue(registry.isActive(qid, 2));
        (, uint64 keyCount, uint64 active) = registry.identity(qid);
        assertEq(keyCount, 2);
        assertEq(active, 2);
    }

    function test_registerKey_onlyController() public {
        bytes32 qid = _identity(alice, SALT);
        vm.prank(bob);
        vm.expectRevert(QIdentityKeyRegistry.NotController.selector);
        registry.registerKey(qid, PK1, DILITHIUM);
    }

    function test_registerKey_unknownIdentity() public {
        vm.prank(alice);
        vm.expectRevert(QIdentityKeyRegistry.UnknownIdentity.selector);
        registry.registerKey(bytes32(uint256(42)), PK1, DILITHIUM);
    }

    function test_registerKey_zeroHash() public {
        bytes32 qid = _identity(alice, SALT);
        vm.prank(alice);
        vm.expectRevert(QIdentityKeyRegistry.ZeroKeyHash.selector);
        registry.registerKey(qid, bytes32(0), DILITHIUM);
    }

    function test_registerKey_algorithmOutsideTheAllowlist() public {
        bytes32 qid = _identity(alice, SALT);
        vm.startPrank(alice);
        vm.expectRevert(QIdentityKeyRegistry.AlgorithmNotAllowed.selector);
        registry.registerKey(qid, PK1, SPHINCS);
        vm.expectRevert(QIdentityKeyRegistry.AlgorithmNotAllowed.selector);
        registry.registerKey(qid, PK1, keccak256("ML-DSA-65"));
        vm.stopPrank();
        (, uint64 keyCount,) = registry.identity(qid);
        assertEq(keyCount, 0, "a refused registration leaves no version behind");
    }

    function test_registerKey_sameKeyHashMayBeRegisteredAgainAsANewVersion() public {
        // The contract does not check possession or uniqueness of a key hash (D-06).
        bytes32 qid = _identity(alice, SALT);
        assertEq(_key(alice, qid, PK1), 1);
        assertEq(_key(alice, qid, PK1), 2);
        bytes32 other = _identity(bob, SALT);
        assertEq(_key(bob, other, PK1), 1);
    }

    /// Without the precompile (a local dev chain) or with a reverting stub in its place (one
    /// INVALID opcode, what a fork shows for it on Foundry before 1.8), the chain's own block
    /// is `block.number`.
    function test_blocks_fallBackToBlockNumberWithoutArbSys() public {
        bytes32 qid = _identity(alice, SALT);
        vm.roll(1_234);
        vm.etch(ARB_SYS, hex"");
        _key(alice, qid, PK1);
        assertEq(registry.keyAt(qid, 1).registeredArbBlock, 1_234, "no code at address 100");
        vm.roll(1_300);
        vm.etch(ARB_SYS, hex"fe");
        vm.prank(alice);
        registry.revokeKey(qid, 1);
        assertEq(registry.keyAt(qid, 1).revokedArbBlock, 1_300, "reverting stub at address 100");
    }

    function testFuzz_registerKey_onlyTheControllerEverSucceeds(address caller, bytes32 pk) public {
        vm.assume(caller != alice && pk != bytes32(0));
        bytes32 qid = _identity(alice, SALT);
        vm.prank(caller);
        vm.expectRevert(QIdentityKeyRegistry.NotController.selector);
        registry.registerKey(qid, pk, DILITHIUM);
    }

    function testFuzz_registerKey_sequenceKeepsExactlyTheLastKeyActive(uint8 count, bytes32 seed) public {
        uint256 n = bound(count, 1, 40);
        bytes32 qid = _identity(alice, SALT);
        for (uint256 i = 1; i <= n; i++) {
            vm.roll(block.number + 1 + (uint256(keccak256(abi.encode(seed, i))) % 5));
            bytes32 pk = keccak256(abi.encode(seed, "pk", i));
            assertEq(_key(alice, qid, pk), i);
        }
        (, uint64 keyCount, uint64 active) = registry.identity(qid);
        assertEq(keyCount, n);
        assertEq(active, n);
        for (uint64 v = 1; v <= n; v++) {
            QIdentityKeyRegistry.Key memory k = registry.keyAt(qid, v);
            assertEq(k.pubKeyHash, keccak256(abi.encode(seed, "pk", uint256(v))));
            if (v < n) {
                assertFalse(registry.isActive(qid, v));
                assertEq(
                    k.revokedBlock, registry.keyAt(qid, v + 1).registeredBlock, "revoked when its successor arrived"
                );
            } else {
                assertTrue(registry.isActive(qid, v));
                assertEq(k.revokedBlock, 0);
            }
        }
    }

    // ---- revokeKey

    function test_revokeKey_activeKeyLeavesNoActiveVersion() public {
        bytes32 qid = _identity(alice, SALT);
        _key(alice, qid, PK1);
        vm.roll(3_000);
        vm.expectEmit(true, true, false, true);
        emit KeyRevoked(qid, 1);
        vm.prank(alice);
        registry.revokeKey(qid, 1);
        assertFalse(registry.isActive(qid, 1));
        assertEq(registry.keyAt(qid, 1).revokedBlock, 3_000);
        assertEq(registry.keyAt(qid, 1).revokedArbBlock, 3_000 + ARB_OFFSET);
        (, uint64 keyCount, uint64 active) = registry.identity(qid);
        assertEq(keyCount, 1);
        assertEq(active, 0);
        // A later key continues the numbering.
        assertEq(_key(alice, qid, PK2), 2);
        assertEq(registry.keyAt(qid, 1).revokedBlock, 3_000, "the earlier revocation block is kept");
    }

    function test_revokeKey_onlyOnce() public {
        bytes32 qid = _identity(alice, SALT);
        _key(alice, qid, PK1);
        vm.startPrank(alice);
        registry.revokeKey(qid, 1);
        vm.expectRevert(QIdentityKeyRegistry.AlreadyRevoked.selector);
        registry.revokeKey(qid, 1);
        vm.stopPrank();
    }

    function test_revokeKey_aKeyRevokedByRotationCannotBeRevokedAgain() public {
        bytes32 qid = _identity(alice, SALT);
        _key(alice, qid, PK1);
        vm.roll(4_000);
        _key(alice, qid, PK2);
        vm.roll(4_100);
        vm.prank(alice);
        vm.expectRevert(QIdentityKeyRegistry.AlreadyRevoked.selector);
        registry.revokeKey(qid, 1);
        assertEq(registry.keyAt(qid, 1).revokedBlock, 4_000);
        assertTrue(registry.isActive(qid, 2), "revoking an old version does not touch the active one");
    }

    function test_revokeKey_unknownVersion() public {
        bytes32 qid = _identity(alice, SALT);
        _key(alice, qid, PK1);
        vm.startPrank(alice);
        vm.expectRevert(QIdentityKeyRegistry.UnknownKeyVersion.selector);
        registry.revokeKey(qid, 0);
        vm.expectRevert(QIdentityKeyRegistry.UnknownKeyVersion.selector);
        registry.revokeKey(qid, 2);
        vm.stopPrank();
    }

    function test_revokeKey_onlyController() public {
        bytes32 qid = _identity(alice, SALT);
        _key(alice, qid, PK1);
        vm.prank(bob);
        vm.expectRevert(QIdentityKeyRegistry.NotController.selector);
        registry.revokeKey(qid, 1);
        vm.prank(bob);
        vm.expectRevert(QIdentityKeyRegistry.UnknownIdentity.selector);
        registry.revokeKey(bytes32(uint256(7)), 1);
        assertTrue(registry.isActive(qid, 1));
    }

    // ---- reads

    function test_keyAt_unknownVersionReverts() public {
        bytes32 qid = _identity(alice, SALT);
        vm.expectRevert(QIdentityKeyRegistry.UnknownKeyVersion.selector);
        registry.keyAt(qid, 1);
        _key(alice, qid, PK1);
        vm.expectRevert(QIdentityKeyRegistry.UnknownKeyVersion.selector);
        registry.keyAt(qid, 0);
        vm.expectRevert(QIdentityKeyRegistry.UnknownKeyVersion.selector);
        registry.keyAt(qid, 2);
    }

    function testFuzz_isActive_falseForAnythingNeverRegistered(bytes32 qid, uint64 version) public view {
        assertFalse(registry.isActive(qid, version));
    }

    function test_noEtherCanBeSent() public {
        vm.deal(alice, 1 ether);
        vm.prank(alice);
        (bool ok,) = address(registry).call{value: 1}("");
        assertFalse(ok, "no receive or fallback: the registry holds no value");
        assertEq(address(registry).balance, 0);
    }
}
