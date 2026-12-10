import { test, before } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import ganache from 'ganache';
import { BrowserProvider, ContractFactory, keccak256, toUtf8Bytes, AbiCoder, id as sid, ZeroHash } from 'ethers';

const art = n => JSON.parse(fs.readFileSync(`out/${n}.json`, 'utf8'));
const DIL = sid('cellframe-dap/dilithium-mode1/sha3-256/dap-sign-v1');
const FAL = sid('cellframe-dap/falcon/sha3-256/dap-sign-v1');
const H = s => keccak256(toUtf8Bytes(s));
let raw, provider, alice, bob, reg, proofs, chainId;

/** Asserts that calling `method` reverts with the custom error `name` (selector checked). */
async function reverts(contract, method, args, name, signer = alice) {
  const selector = contract.interface.getError(name).selector;
  const data = contract.interface.encodeFunctionData(method, args);
  const from = await signer.getAddress(), to = await contract.getAddress();
  await assert.rejects(
    raw.request({ method: 'eth_call', params: [{ from, to, data }, 'latest'] }),
    e => String(e.data ?? e.message).startsWith(selector) || String(e.message).includes(selector),
    `expected ${name} (${selector})`);
}

before(async () => {
  // Local in-process EVM; chainId set to Robinhood testnet so qid derivation matches it.
  raw = ganache.provider({ logging: { quiet: true }, chain: { chainId: 46630, hardfork: 'shanghai', vmErrorsOnRPCResponse: true }, wallet: { totalAccounts: 3 } });
  provider = new BrowserProvider(raw);
  [alice, bob] = await Promise.all([provider.getSigner(0), provider.getSigner(1)]);
  chainId = (await provider.getNetwork()).chainId;
  const a = art('QIdentityKeyRegistry'), b = art('QProofRegistry');
  reg = await (await new ContractFactory(a.abi, a.bytecode, alice).deploy([DIL, FAL])).waitForDeployment();
  proofs = await (await new ContractFactory(b.abi, b.bytecode, alice).deploy(await reg.getAddress())).waitForDeployment();
});

test('qid is deterministic and domain/chain/controller-scoped', async () => {
  const salt = H('salt-1');
  const expected = keccak256(AbiCoder.defaultAbiCoder().encode(['bytes32', 'uint256', 'address', 'bytes32'],
    [H('QLAYER:QID:v1'), chainId, await alice.getAddress(), salt]));
  assert.equal(await reg.qidFor(await alice.getAddress(), salt), expected);
  assert.notEqual(await reg.qidFor(await bob.getAddress(), salt), expected);
  await (await reg.createIdentity(salt)).wait();
  assert.equal(await reg.controllerOf(expected), await alice.getAddress());
  await reverts(reg, 'createIdentity', [salt], 'IdentityExists');
});

test('key registration: controller only, allowlist, non-zero, monotonic versions, rotation history', async () => {
  const qid = await reg.qidFor(await alice.getAddress(), H('salt-1'));
  await reverts(reg, 'registerKey', [qid, H('k1'), DIL], 'NotController', bob);
  await reverts(reg, 'registerKey', [H('nope'), H('k1'), DIL], 'UnknownIdentity');
  await reverts(reg, 'registerKey', [qid, H('k1'), H('ML-DSA-65')], 'AlgorithmNotAllowed');
  await reverts(reg, 'registerKey', [qid, ZeroHash, DIL], 'ZeroKeyHash');
  const r1 = await (await reg.registerKey(qid, H('k1'), DIL)).wait();
  const ev = r1.logs.map(l => reg.interface.parseLog(l)).find(l => l.name === 'KeyRegistered');
  assert.equal(ev.args.version, 1n);
  await (await reg.registerKey(qid, H('k2'), FAL)).wait(); // rotation
  const [, count, active] = await reg.identity(qid);
  assert.equal(count, 2n); assert.equal(active, 2n);
  const k1 = await reg.keyAt(qid, 1), k2 = await reg.keyAt(qid, 2);
  assert.equal(k1.pubKeyHash, H('k1')); assert.ok(k1.revokedBlock > 0n, 'old key revoked at rotation');
  assert.equal(k2.revokedBlock, 0n);
  // ganache has no ArbSys precompile, so the chain's own block falls back to block.number.
  assert.equal(k1.registeredArbBlock, k1.registeredBlock); assert.equal(k1.revokedArbBlock, k1.revokedBlock);
  assert.equal(k2.revokedArbBlock, 0n);
  assert.equal(await reg.isActive(qid, 1), false);
  assert.equal(await reg.isActive(qid, 2), true);
  await reverts(reg, 'keyAt', [qid, 3], 'UnknownKeyVersion');
});

test('anchoring: controller only, active key only, duplicates rejected, records immutable', async () => {
  const qid = await reg.qidFor(await alice.getAddress(), H('salt-1'));
  const c = H('commitment-1');
  await reverts(proofs, 'anchorProof', [ZeroHash, qid, 2], 'ZeroCommitment');
  await reverts(proofs, 'anchorProof', [c, qid, 2], 'NotController', bob);
  await reverts(proofs, 'anchorProof', [c, qid, 1], 'KeyNotActive'); // rotated-out key
  await reverts(proofs, 'anchorProof', [c, qid, 9], 'KeyNotActive');
  const rc = await (await proofs.anchorProof(c, qid, 2)).wait();
  console.log(`  local EVM gas: anchorProof=${rc.gasUsed}`);
  const a = await proofs.getAnchor(c, qid);
  assert.equal(a.qid, qid); assert.equal(a.keyVersion, 2n); assert.equal(a.submitter, await alice.getAddress());
  assert.equal(a.arbBlockNumber, a.blockNumber, 'no ArbSys on ganache: falls back to block.number');
  assert.equal(await proofs.isAnchored(c, qid), true);
  await reverts(proofs, 'anchorProof', [c, qid, 2], 'AlreadyAnchored');
  await reverts(proofs, 'getAnchor', [H('unknown'), qid], 'NotAnchored');
  assert.equal(await proofs.isAnchored(H('unknown'), qid), false);
});

test('revocation: controller only, once, blocks new anchors, keeps history', async () => {
  const qid = await reg.qidFor(await alice.getAddress(), H('salt-1'));
  await reverts(reg, 'revokeKey', [qid, 2], 'NotController', bob);
  await (await reg.revokeKey(qid, 2)).wait();
  await reverts(reg, 'revokeKey', [qid, 2], 'AlreadyRevoked');
  await reverts(reg, 'revokeKey', [qid, 7], 'UnknownKeyVersion');
  const [, , active] = await reg.identity(qid);
  assert.equal(active, 0n);
  await reverts(proofs, 'anchorProof', [H('commitment-2'), qid, 2], 'KeyNotActive');
  const old = await proofs.getAnchor(H('commitment-1'), qid);
  assert.equal(old.keyVersion, 2n, 'historical anchor still inspectable after revocation');
});

test('identities are isolated per controller', async () => {
  await (await reg.connect(bob).createIdentity(H('salt-1'))).wait();
  const qb = await reg.qidFor(await bob.getAddress(), H('salt-1'));
  const qa = await reg.qidFor(await alice.getAddress(), H('salt-1'));
  assert.notEqual(qa, qb);
  await reverts(reg, 'registerKey', [qb, H('x'), DIL], 'NotController');
});

test('the same commitment under another identity is an independent record (C-F1 fix)', async () => {
  const qa = await reg.qidFor(await alice.getAddress(), H('salt-1'));
  const qb = await reg.qidFor(await bob.getAddress(), H('salt-1'));
  const c = H('commitment-1'); // already anchored by alice under qa
  await (await reg.connect(bob).registerKey(qb, H('kb'), FAL)).wait();
  await (await proofs.connect(bob).anchorProof(c, qb, 1)).wait(); // does not revert: not shared with qa
  const a = await proofs.getAnchor(c, qa), b = await proofs.getAnchor(c, qb);
  assert.equal(a.submitter, await alice.getAddress()); assert.equal(a.keyVersion, 2n, "alice record is unchanged");
  assert.equal(b.submitter, await bob.getAddress()); assert.equal(b.keyVersion, 1n);
  assert.equal(await proofs.isAnchored(c, H('some other qid')), false);
  await reverts(proofs, 'getAnchor', [c, H('some other qid')], 'NotAnchored');
  await reverts(proofs, 'anchorProof', [c, qb, 1], 'AlreadyAnchored', bob);
});
