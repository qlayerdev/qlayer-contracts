// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {ArbBlock} from "./ArbBlock.sol";
import {QIdentityKeyRegistry} from "./QIdentityKeyRegistry.sol";

/// @title QLAYER proof commitment registry (Genesis, PRD §8)
/// @notice Records that a QID controller anchored a QLP-001 commitment while a given key
///         version was active. Immutable records, no admin, no value custody.
/// @dev    Anchoring does NOT imply the signature is valid or the claim is true: the
///         contract never sees or verifies the signature (PRD §9 "Anchored").
/// @custom:version 2 Anchors are keyed by (qid, commitment), so another identity can no
///         longer take a commitment first (fix for C-F1), and record the chain's own block
///         next to `block.number` (fix for C-F2).
contract QProofRegistry {
    struct Anchor {
        bytes32 qid;
        uint64 keyVersion;
        uint64 blockNumber;    // Solidity block.number: the parent chain's block on Arbitrum Orbit chains
        uint64 arbBlockNumber; // the chain's own block (ArbSys.arbBlockNumber); block.number elsewhere
        address submitter;
    }

    QIdentityKeyRegistry public immutable identities;
    /// qid => commitment => anchor. One record per identity and commitment.
    mapping(bytes32 => mapping(bytes32 => Anchor)) private anchors;

    event ProofAnchored(bytes32 indexed commitment, bytes32 indexed qid, uint64 keyVersion, address submitter);

    error ZeroCommitment();
    error AlreadyAnchored();
    error NotController();
    error KeyNotActive();
    error NotAnchored();

    constructor(QIdentityKeyRegistry registry) {
        identities = registry;
    }

    /// @dev The same commitment anchored twice under one identity reverts; under another
    ///      identity it is an independent record.
    function anchorProof(bytes32 commitment, bytes32 qid, uint64 keyVersion) external {
        if (commitment == bytes32(0)) revert ZeroCommitment();
        if (anchors[qid][commitment].blockNumber != 0) revert AlreadyAnchored();
        if (identities.controllerOf(qid) != msg.sender) revert NotController();
        if (!identities.isActive(qid, keyVersion)) revert KeyNotActive();
        anchors[qid][commitment] = Anchor(qid, keyVersion, uint64(block.number), ArbBlock.number(), msg.sender);
        emit ProofAnchored(commitment, qid, keyVersion, msg.sender);
    }

    function getAnchor(bytes32 commitment, bytes32 qid) external view returns (Anchor memory a) {
        a = anchors[qid][commitment];
        if (a.blockNumber == 0) revert NotAnchored();
    }

    function isAnchored(bytes32 commitment, bytes32 qid) external view returns (bool) {
        return anchors[qid][commitment].blockNumber != 0;
    }
}
