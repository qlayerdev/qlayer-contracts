// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {QIdentityKeyRegistry} from "./QIdentityKeyRegistry.sol";

/// @title QLAYER proof commitment registry (Genesis, PRD §8)
/// @notice Records that a QID controller anchored a QLP-001 commitment while a given key
///         version was active. Immutable records, no admin, no value custody.
/// @dev    Anchoring does NOT imply the signature is valid or the claim is true: the
///         contract never sees or verifies the signature (PRD §9 "Anchored").
contract QProofRegistry {
    struct Anchor {
        bytes32 qid;
        uint64 keyVersion;
        uint64 blockNumber;
        address submitter;
    }

    QIdentityKeyRegistry public immutable identities;
    mapping(bytes32 => Anchor) private anchors;

    event ProofAnchored(bytes32 indexed commitment, bytes32 indexed qid, uint64 keyVersion, address submitter);

    error ZeroCommitment();
    error AlreadyAnchored();
    error NotController();
    error KeyNotActive();
    error NotAnchored();

    constructor(QIdentityKeyRegistry registry) {
        identities = registry;
    }

    /// @dev Duplicate commitments revert (deterministic first-writer behaviour).
    function anchorProof(bytes32 commitment, bytes32 qid, uint64 keyVersion) external {
        if (commitment == bytes32(0)) revert ZeroCommitment();
        if (anchors[commitment].blockNumber != 0) revert AlreadyAnchored();
        if (identities.controllerOf(qid) != msg.sender) revert NotController();
        if (!identities.isActive(qid, keyVersion)) revert KeyNotActive();
        anchors[commitment] = Anchor(qid, keyVersion, uint64(block.number), msg.sender);
        emit ProofAnchored(commitment, qid, keyVersion, msg.sender);
    }

    function getAnchor(bytes32 commitment) external view returns (Anchor memory a) {
        a = anchors[commitment];
        if (a.blockNumber == 0) revert NotAnchored();
    }
}
