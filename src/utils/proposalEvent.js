const PROPOSAL_CREATED = 'ProposalCreated(uint256,address,address[],uint256[],string[],bytes[],uint256,uint256,string)';

function decodeProposalCreated(data) {
    const bytes = Buffer.from(data.replace(/^0x/, ''), 'hex');
    const word = (offset) => BigInt(`0x${bytes.subarray(offset, offset + 32).toString('hex')}`);
    const number = (offset) => Number(word(offset));
    const blob = (offset) => bytes.subarray(offset + 32, offset + 32 + number(offset));
    const words = (offset) => Array.from({ length: number(offset) }, (_, i) => word(offset + 32 + 32 * i));
    const blobs = (offset) => {
        const base = offset + 32;
        return Array.from({ length: number(offset) }, (_, i) => blob(base + number(base + 32 * i)));
    };

    return {
        id: word(0),
        proposer: `0x${word(32).toString(16).padStart(40, '0')}`,
        targets: words(number(64)).map((t) => `0x${t.toString(16).padStart(40, '0')}`),
        values: words(number(96)),
        signatures: blobs(number(128)).map((s) => s.toString('utf-8')),
        calldatas: blobs(number(160)).map((c) => `0x${c.toString('hex')}`),
        description: Buffer.from(blob(number(256))),
    };
}

module.exports = { PROPOSAL_CREATED, decodeProposalCreated };
