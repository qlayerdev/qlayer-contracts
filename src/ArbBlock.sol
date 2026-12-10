// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

/// @title The chain's own block number
/// @notice On Arbitrum Orbit chains such as Robinhood Chain, Solidity's `block.number` is the
///         parent chain's block number. This library reads the chain's own block number from
///         the ArbSys precompile at address 100 and falls back to `block.number` on a chain
///         without that precompile (a local dev chain, Ethereum).
/// @dev    Fix for finding C-F2: with `block.number` alone, a revocation and an anchor made
///         within the same parent block could not be ordered.
///
///         The call forwards at most `ARB_SYS_GAS`. The live precompile needs about 1,000 gas;
///         the cap matters where address 100 holds a stub instead, such as a fork, where the
///         stub is a single INVALID opcode that burns everything it is given.
library ArbBlock {
    address internal constant ARB_SYS = address(100);
    uint256 internal constant ARB_SYS_GAS = 30_000;

    function number() internal view returns (uint64) {
        (bool ok, bytes memory data) =
            ARB_SYS.staticcall{gas: ARB_SYS_GAS}(abi.encodeWithSignature("arbBlockNumber()"));
        if (ok && data.length == 32) return uint64(abi.decode(data, (uint256)));
        return uint64(block.number);
    }
}
