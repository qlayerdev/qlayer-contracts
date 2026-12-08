import solc from 'solc';
import fs from 'node:fs';
const sources = Object.fromEntries(fs.readdirSync('src').map(f => [f, { content: fs.readFileSync('src/' + f, 'utf8') }]));
const input = { language: 'Solidity', sources, settings: { optimizer: { enabled: true, runs: 200 }, evmVersion: 'shanghai',
  outputSelection: { '*': { '*': ['abi', 'evm.bytecode.object', 'evm.deployedBytecode.object'] } } } };
const out = JSON.parse(solc.compile(JSON.stringify(input), { import: p => ({ contents: fs.readFileSync('src/' + p.replace(/^\.\//, ''), 'utf8') }) }));
const errs = (out.errors || []).filter(e => e.severity === 'error');
for (const e of out.errors || []) console.error(e.formattedMessage);
if (errs.length) process.exit(1);
fs.mkdirSync('out', { recursive: true });
for (const [file, cs] of Object.entries(out.contracts)) for (const [name, c] of Object.entries(cs))
  fs.writeFileSync(`out/${name}.json`, JSON.stringify({ compiler: solc.version(), abi: c.abi, bytecode: '0x' + c.evm.bytecode.object }, null, 1));
console.log('compiled with', solc.version(), Object.keys(out.contracts));
