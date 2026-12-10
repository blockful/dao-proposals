const fs = require('fs');
const path = require('path');
const { execFileSync } = require('child_process');

const { PROPOSAL_CREATED, decodeProposalCreated } = require('./proposalEvent');

const ANTICAPTURE_API = 'https://app.anticapture.com/api/gateful';
const registry = JSON.parse(fs.readFileSync(path.resolve(__dirname, '..', 'dao-registry.json'), 'utf-8'));

function usage() {
    console.log('Usage: node src/utils/fetchLiveProposal.js <PROPOSAL_URL_OR_ID> <OUTPUT_DIR>');
    console.log('');
    console.log('Fetches a live proposal from the Anticapture API and checks it against its ProposalCreated event.');
    console.log('Needs MAINNET_RPC_URL, read from .env when unset.');
    console.log('');
    console.log('Examples:');
    console.log('  node src/utils/fetchLiveProposal.js https://app.anticapture.com/uni/proposals/104 src/uniswap/proposals/proposal-104');
    console.log('  node src/utils/fetchLiveProposal.js https://ens.gov.blockful.io/proposals/<ID> src/ens/proposals/ep-6-32');
    console.log('  node src/utils/fetchLiveProposal.js <ENS_PROPOSAL_ID> src/ens/proposals/ep-6-32');
    process.exit(1);
}

// A URL names a DAO by its registry key, its Anticapture id or its Tally slug
function daoKeyFromSlug(slug) {
    const name = slug.toLowerCase();
    if (registry.daos[name]) return name;
    const match = Object.entries(registry.daos).find(([, dao]) => dao.anticaptureId === name || dao.tallySlug === name);
    return match ? match[0] : name;
}

function parseLiveRef(input) {
    const id = input.match(/\/proposals?\/(\d+)/) || input.match(/^(\d+)$/);
    if (!id) return null;
    const slug =
        input.match(/anticapture\.com\/([^/]+)\//i) ||
        input.match(/\/\/([^./]+)\.gov\.blockful\.io\//i) ||
        input.match(/\/gov\/([^/]+)\/proposal/i);
    return { dao: slug ? daoKeyFromSlug(slug[1]) : 'ens', id: id[1] };
}

function cast(args) {
    return execFileSync('cast', args, {
        encoding: 'utf-8',
        stdio: ['ignore', 'pipe', 'pipe'],
        maxBuffer: 50 * 1024 * 1024,
    }).trim();
}

async function fetchLiveProposal(daoKey, onchainId, outputDir) {
    const dao = registry.daos[daoKey];
    if (!dao || !dao.anticaptureId) throw new Error(`"${daoKey}" has no anticaptureId in src/dao-registry.json`);
    if (!dao.contracts.governor) throw new Error(`${dao.name} has no governor to read the proposal event from`);
    const rpc = process.env.MAINNET_RPC_URL;
    if (!rpc) throw new Error('MAINNET_RPC_URL is not set');

    const url = `${ANTICAPTURE_API}/${dao.anticaptureId}/proposals/${onchainId}?lean=false`;
    console.log(`Fetching ${dao.name} proposal ${onchainId} from the Anticapture API...`);
    const response = await fetch(url);
    if (!response.ok) {
        throw new Error(`Anticapture returned ${response.status} for ${url}: ${(await response.text()).slice(0, 200)}`);
    }
    const proposal = await response.json();
    if (!proposal.txHash || !Array.isArray(proposal.targets) || !Array.isArray(proposal.calldatas)) {
        throw new Error('the Anticapture response has no txHash or calls');
    }

    // The API returns neither the creation block nor Bravo-style signatures, so both come from the creation receipt
    const receipt = JSON.parse(cast(['receipt', proposal.txHash, '--json', '--rpc-url', rpc]));
    const topic = cast(['keccak', PROPOSAL_CREATED]);
    const event = receipt.logs
        .filter((log) => log.address.toLowerCase() === dao.contracts.governor.toLowerCase() && log.topics[0] === topic)
        .map((log) => decodeProposalCreated(log.data))
        .find((created) => created.id === BigInt(onchainId));
    if (!event) throw new Error(`no ProposalCreated for ${onchainId} in ${proposal.txHash}`);

    const count = proposal.targets.length;
    if ([event.targets.length, proposal.values.length, proposal.calldatas.length].some((n) => n !== count)) {
        throw new Error(`Anticapture lists ${count} calls, the chain has ${event.targets.length}`);
    }
    const executableCalls = proposal.targets.map((target, i) => {
        const differs = [];
        if (target.toLowerCase() !== event.targets[i]) differs.push('target');
        if (BigInt(proposal.values[i] || 0) !== event.values[i]) differs.push('value');
        if (proposal.calldatas[i].toLowerCase() !== event.calldatas[i]) differs.push('calldata');
        if (differs.length) throw new Error(`call ${i}: the Anticapture ${differs.join(', ')} differs from the chain`);
        const selector = event.signatures[i] ? cast(['sig', event.signatures[i]]) : '';
        return {
            target: cast(['to-check-sum-address', target]),
            calldata: selector ? `${selector}${proposal.calldatas[i].slice(2)}` : proposal.calldatas[i],
            value: String(proposal.values[i] || '0'),
        };
    });

    let description = Buffer.from(proposal.description || '', 'utf-8');
    if (!description.equals(event.description)) {
        console.log('The Anticapture description differs from the on-chain bytes, so the on-chain bytes are saved.');
        description = event.description;
    }

    const calldataJson = {
        proposalId: String(onchainId),
        blockNumber: Number(BigInt(receipt.blockNumber)),
        votingStart: proposal.startBlock,
        votingEnd: proposal.endBlock,
        createdAt: new Date(proposal.timestamp * 1000).toISOString(),
        executableCalls,
    };

    const resolvedDir = path.resolve(outputDir);
    fs.mkdirSync(resolvedDir, { recursive: true });
    fs.writeFileSync(path.join(resolvedDir, 'proposalCalldata.json'), JSON.stringify(calldataJson, null, 2));
    fs.writeFileSync(path.join(resolvedDir, 'proposalDescription.md'), description);

    console.log(`\n${proposal.title || '(untitled)'}`);
    console.log(`  Status: ${proposal.status}, created at block ${calldataJson.blockNumber} (${proposal.txHash})`);
    console.log(`  Proposer: ${proposal.proposerAccountId}`);
    executableCalls.forEach((call, i) => {
        const signature = event.signatures[i] ? ` ${event.signatures[i]}` : '';
        console.log(`  Call ${i + 1}: ${call.target} value ${call.value}${signature} ${call.calldata.slice(0, 10)}`);
    });
    console.log(`\nWrote proposalCalldata.json and proposalDescription.md to ${resolvedDir}`);
}

function loadEnv() {
    const file = path.resolve(__dirname, '..', '..', '.env');
    if (!fs.existsSync(file)) return;
    for (const line of fs.readFileSync(file, 'utf-8').split('\n')) {
        const match = line.match(/^\s*(?:export\s+)?(\w+)=(.*)$/);
        if (match && !process.env[match[1]]) process.env[match[1]] = match[2].trim().replace(/^['"]|['"]$/g, '');
    }
}

if (require.main === module) {
    const [input, outputDir] = process.argv.slice(2);
    if (!input || !outputDir) usage();
    const ref = parseLiveRef(input);
    if (!ref) {
        console.error(`Error: cannot read a proposal ID from "${input}"`);
        usage();
    }
    loadEnv();
    fetchLiveProposal(ref.dao, ref.id, outputDir).catch((error) => {
        console.error(`Error fetching live proposal: ${error.message}`);
        process.exit(1);
    });
}

module.exports = { fetchLiveProposal, daoKeyFromSlug, parseLiveRef };
