// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {Script} from "forge-std/Script.sol";
import {QIdentityKeyRegistry} from "../src/QIdentityKeyRegistry.sol";
import {QProofRegistry} from "../src/QProofRegistry.sol";

/// Deploys the two Genesis registries and records their addresses.
///
///   local:    anvil &  forge script script/Deploy.s.sol --rpc-url http://127.0.0.1:8545 --broadcast --account <name>
///   testnet:  forge script script/Deploy.s.sol --rpc-url $RPC --broadcast --account <name>      (decision D-08)
///
/// The deployer key comes from the forge command line (`--account` names an encrypted
/// `cast wallet` keystore; `--ledger` also works). It is never read from this repository.
/// Refuses every chain except the Robinhood testnet and a local dev chain; in particular it
/// cannot deploy to mainnet 4663.
contract Deploy is Script {
    uint256 internal constant TESTNET_CHAIN_ID = 46630;
    uint256 internal constant MAINNET_CHAIN_ID = 4663;
    uint256 internal constant LOCAL_CHAIN_ID = 31337;

    /// Version of the registries in src/ (see @custom:version in the contracts), recorded in
    /// the deployment JSON so a stale record is detected (test_fork_recordedDeployment...).
    uint256 public constant CONTRACTS_VERSION = 2;

    string internal constant DILITHIUM = "cellframe-dap/dilithium-mode1/sha3-256/dap-sign-v1";
    string internal constant FALCON = "cellframe-dap/falcon/sha3-256/dap-sign-v1";

    error MainnetDeploymentForbidden();
    error UnsupportedChain(uint256 chainId);

    /// Name of the deployment record for the current chain; reverts for any other chain.
    function network() public view returns (string memory) {
        if (block.chainid == MAINNET_CHAIN_ID) revert MainnetDeploymentForbidden();
        if (block.chainid == TESTNET_CHAIN_ID) return "testnet";
        if (block.chainid == LOCAL_CHAIN_ID) return "local";
        revert UnsupportedChain(block.chainid);
    }

    /// The immutable algorithm allowlist: keccak256 of the exact AlgorithmId strings.
    function allowlist() public pure returns (bytes32[] memory allowed) {
        allowed = new bytes32[](2);
        allowed[0] = keccak256(bytes(DILITHIUM));
        allowed[1] = keccak256(bytes(FALCON));
    }

    function deploy() public returns (QIdentityKeyRegistry registry, QProofRegistry proofs) {
        network();
        registry = new QIdentityKeyRegistry(allowlist());
        proofs = new QProofRegistry(registry);
    }

    function run() external {
        string memory name = network();
        vm.startBroadcast();
        (QIdentityKeyRegistry registry, QProofRegistry proofs) = deploy();
        vm.stopBroadcast();

        string memory algorithms = "algorithms";
        vm.serializeBytes32(algorithms, DILITHIUM, keccak256(bytes(DILITHIUM)));
        string memory algorithmsJson = vm.serializeBytes32(algorithms, FALCON, keccak256(bytes(FALCON)));

        string memory root = "deployment";
        vm.serializeUint(root, "schemaVersion", 1);
        vm.serializeUint(root, "contractsVersion", CONTRACTS_VERSION);
        vm.serializeUint(root, "chainId", block.chainid);
        vm.serializeString(root, "network", name);
        vm.serializeAddress(root, "identityKeyRegistry", address(registry));
        vm.serializeAddress(root, "proofRegistry", address(proofs));
        // No block number is recorded: the script only simulates, and on Robinhood Chain
        // `block.number` is the parent chain's block (finding C-F2). The creation receipts in
        // broadcast/Deploy.s.sol/<chainId>/run-latest.json hold the real blocks.
        vm.serializeString(root, "compiler", "solc 0.8.28, evm shanghai, optimizer 200 runs");
        string memory json = vm.serializeString(root, "algorithmHashes", algorithmsJson);
        vm.writeJson(json, string.concat("deployments/", name, ".json"));
    }
}
