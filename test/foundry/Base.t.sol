// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {QIdentityKeyRegistry} from "../../src/QIdentityKeyRegistry.sol";
import {QProofRegistry} from "../../src/QProofRegistry.sol";

/// Stands in for Arbitrum's ArbSys precompile (address 100) in the local EVM. The chain's own
/// block is `block.number + 1_000_000`, so a test can tell the two block sources apart.
contract MockArbSys {
    function arbBlockNumber() external view returns (uint256) {
        return block.number + 1_000_000;
    }
}

/// An ArbSys whose block number a test sets by hand, to move the chain's own block while
/// `block.number` stands still (several chain blocks share one parent block).
contract SettableArbSys {
    uint256 internal current;

    function set(uint256 value) external {
        current = value;
    }

    function arbBlockNumber() external view returns (uint256) {
        return current;
    }
}

/// Shared deployment for the Foundry lane: the two registries exactly as the deployment
/// script creates them, with a mock ArbSys so the chain's own block differs from
/// `block.number` as it does on Robinhood Chain.
///
/// The suite runs on the local chain id, not the Robinhood one. Foundry 1.8 and later know
/// 46630 and 4663 as Arbitrum chains and answer `ArbSys.arbBlockNumber()` at address 100
/// themselves there (the fork's L2 block, or `block.number` without a fork), so code placed
/// at that address with `vm.etch` is never reached for that selector. On a chain id Foundry
/// does not treat as Arbitrum the mock is honoured by every Foundry version. The tests that
/// depend on the chain id (QID derivation) set it explicitly.
abstract contract RegistryTest is Test {
    uint256 internal constant LOCAL_CHAIN_ID = 31337;
    uint256 internal constant TESTNET_CHAIN_ID = 46630;
    uint256 internal constant MAINNET_CHAIN_ID = 4663;
    address internal constant ARB_SYS = address(100);
    uint64 internal constant ARB_OFFSET = 1_000_000;

    /// keccak256 of the exact AlgorithmId strings in backend/crates/qlayer-types.
    bytes32 internal constant DILITHIUM = keccak256("cellframe-dap/dilithium-mode1/sha3-256/dap-sign-v1");
    bytes32 internal constant FALCON = keccak256("cellframe-dap/falcon/sha3-256/dap-sign-v1");
    bytes32 internal constant SPHINCS = keccak256("cellframe-dap/sphincsplus");

    QIdentityKeyRegistry internal registry;
    QProofRegistry internal proofs;

    address internal alice = makeAddr("alice");
    address internal bob = makeAddr("bob");

    function setUp() public virtual {
        vm.chainId(LOCAL_CHAIN_ID);
        vm.roll(1_000);
        vm.etch(ARB_SYS, type(MockArbSys).runtimeCode);
        vm.label(ARB_SYS, "ArbSys");
        bytes32[] memory allowed = new bytes32[](2);
        allowed[0] = DILITHIUM;
        allowed[1] = FALCON;
        registry = new QIdentityKeyRegistry(allowed);
        proofs = new QProofRegistry(registry);
    }

    /// What the mock ArbSys reports for the current block.
    function _arbBlock() internal view returns (uint64) {
        return uint64(block.number) + ARB_OFFSET;
    }

    function _identity(address controller, bytes32 salt) internal returns (bytes32 qid) {
        vm.prank(controller);
        qid = registry.createIdentity(salt);
    }

    function _key(address controller, bytes32 qid, bytes32 pubKeyHash) internal returns (uint64 version) {
        vm.prank(controller);
        version = registry.registerKey(qid, pubKeyHash, DILITHIUM);
    }
}
