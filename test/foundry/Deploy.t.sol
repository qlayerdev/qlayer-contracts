// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {Deploy} from "../../script/Deploy.s.sol";
import {QIdentityKeyRegistry} from "../../src/QIdentityKeyRegistry.sol";
import {QProofRegistry} from "../../src/QProofRegistry.sol";

contract DeployTest is Test {
    Deploy internal script;

    function setUp() public {
        script = new Deploy();
    }

    function test_refusesMainnet() public {
        vm.chainId(4663);
        vm.expectRevert(Deploy.MainnetDeploymentForbidden.selector);
        script.network();
        vm.expectRevert(Deploy.MainnetDeploymentForbidden.selector);
        script.deploy();
    }

    function testFuzz_refusesEveryChainExceptTestnetAndLocal(uint64 chainId) public {
        vm.assume(chainId != 46630 && chainId != 31337 && chainId != 4663);
        vm.chainId(chainId);
        vm.expectRevert(abi.encodeWithSelector(Deploy.UnsupportedChain.selector, uint256(chainId)));
        script.deploy();
    }

    function test_namesTheDeploymentRecordAfterTheChain() public {
        vm.chainId(46630);
        assertEq(script.network(), "testnet");
        vm.chainId(31337);
        assertEq(script.network(), "local");
    }

    function test_deploysBothRegistriesWiredTogetherWithTheAllowlist() public {
        vm.chainId(46630);
        (QIdentityKeyRegistry registry, QProofRegistry proofs) = script.deploy();
        assertEq(address(proofs.identities()), address(registry));
        assertTrue(registry.algorithmAllowed(keccak256("cellframe-dap/dilithium-mode1/sha3-256/dap-sign-v1")));
        assertTrue(registry.algorithmAllowed(keccak256("cellframe-dap/falcon/sha3-256/dap-sign-v1")));
        assertFalse(registry.algorithmAllowed(keccak256("cellframe-dap/sphincsplus")));
        assertEq(script.allowlist().length, 2);
    }
}
