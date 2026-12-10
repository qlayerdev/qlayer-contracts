// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {ArbBlock} from "./ArbBlock.sol";

/// @title QLAYER identity + key registry (Genesis, PRD FR-03 / §8)
/// @notice Binds versioned public-key commitments to a wallet controller and keeps
///         append-only key history. No value custody, no admin, not upgradeable.
/// @dev    This contract does NOT verify post-quantum signatures or proof of possession.
///         `pubKeyHash` is SHA-256 of the provider's serialized public key (QLP-001 key.id);
///         possession is checked off-chain by the registering client only.
///         Controller authority is a classical EVM account (bootstrap trust, PRD §9).
/// @custom:version 2 Records the chain's own block next to `block.number` (fix for C-F2).
contract QIdentityKeyRegistry {
    struct Key {
        bytes32 pubKeyHash;
        bytes32 algorithm;         // keccak256 of the exact AlgorithmId string
        uint64 registeredBlock;    // Solidity block.number: the parent chain's block on Arbitrum Orbit chains
        uint64 revokedBlock;       // 0 = not revoked
        uint64 registeredArbBlock; // the chain's own block (ArbSys.arbBlockNumber); block.number elsewhere
        uint64 revokedArbBlock;    // 0 = not revoked
    }
    struct Identity {
        address controller;
        uint64 keyCount;        // versions are 1..keyCount
        uint64 activeVersion;   // 0 = none
    }

    bytes32 public constant QID_DOMAIN = keccak256("QLAYER:QID:v1");

    mapping(bytes32 => bool) public algorithmAllowed;
    mapping(bytes32 => Identity) private identities;
    mapping(bytes32 => mapping(uint64 => Key)) private keys;

    event AlgorithmAllowed(bytes32 indexed algorithm);
    event IdentityCreated(bytes32 indexed qid, address indexed controller, bytes32 salt);
    event KeyRegistered(bytes32 indexed qid, uint64 indexed version, bytes32 pubKeyHash, bytes32 algorithm);
    event KeyRevoked(bytes32 indexed qid, uint64 indexed version);

    error IdentityExists();
    error UnknownIdentity();
    error NotController();
    error AlgorithmNotAllowed();
    error ZeroKeyHash();
    error UnknownKeyVersion();
    error AlreadyRevoked();

    /// @param allowed Immutable algorithm allowlist; deprecation requires a new deployment.
    constructor(bytes32[] memory allowed) {
        for (uint256 i = 0; i < allowed.length; i++) {
            algorithmAllowed[allowed[i]] = true;
            emit AlgorithmAllowed(allowed[i]);
        }
    }

    function qidFor(address controller, bytes32 salt) public view returns (bytes32) {
        return keccak256(abi.encode(QID_DOMAIN, block.chainid, controller, salt));
    }

    function createIdentity(bytes32 salt) external returns (bytes32 qid) {
        qid = qidFor(msg.sender, salt);
        if (identities[qid].controller != address(0)) revert IdentityExists();
        identities[qid].controller = msg.sender;
        emit IdentityCreated(qid, msg.sender, salt);
    }

    modifier onlyController(bytes32 qid) {
        address c = identities[qid].controller;
        if (c == address(0)) revert UnknownIdentity();
        if (c != msg.sender) revert NotController();
        _;
    }

    /// @notice Adds a new key version and makes it active. The previous active key, if any,
    ///         is revoked at this block (rotation). History is never rewritten.
    function registerKey(bytes32 qid, bytes32 pubKeyHash, bytes32 algorithm)
        external
        onlyController(qid)
        returns (uint64 version)
    {
        if (pubKeyHash == bytes32(0)) revert ZeroKeyHash();
        if (!algorithmAllowed[algorithm]) revert AlgorithmNotAllowed();
        uint64 arbBlock = ArbBlock.number();
        Identity storage id = identities[qid];
        if (id.activeVersion != 0) {
            Key storage previous = keys[qid][id.activeVersion];
            previous.revokedBlock = uint64(block.number);
            previous.revokedArbBlock = arbBlock;
            emit KeyRevoked(qid, id.activeVersion);
        }
        version = ++id.keyCount;
        keys[qid][version] = Key(pubKeyHash, algorithm, uint64(block.number), 0, arbBlock, 0);
        id.activeVersion = version;
        emit KeyRegistered(qid, version, pubKeyHash, algorithm);
    }

    function revokeKey(bytes32 qid, uint64 version) external onlyController(qid) {
        Key storage k = keys[qid][version];
        if (k.registeredBlock == 0) revert UnknownKeyVersion();
        if (k.revokedBlock != 0) revert AlreadyRevoked();
        k.revokedBlock = uint64(block.number);
        k.revokedArbBlock = ArbBlock.number();
        if (identities[qid].activeVersion == version) identities[qid].activeVersion = 0;
        emit KeyRevoked(qid, version);
    }

    function identity(bytes32 qid) external view returns (address controller, uint64 keyCount, uint64 activeVersion) {
        Identity storage id = identities[qid];
        return (id.controller, id.keyCount, id.activeVersion);
    }

    function keyAt(bytes32 qid, uint64 version) external view returns (Key memory) {
        Key memory k = keys[qid][version];
        if (k.registeredBlock == 0) revert UnknownKeyVersion();
        return k;
    }

    /// @notice True if `version` was registered and not revoked at the current block.
    function isActive(bytes32 qid, uint64 version) public view returns (bool) {
        Key storage k = keys[qid][version];
        return k.registeredBlock != 0 && k.revokedBlock == 0;
    }

    function controllerOf(bytes32 qid) external view returns (address) {
        return identities[qid].controller;
    }
}
