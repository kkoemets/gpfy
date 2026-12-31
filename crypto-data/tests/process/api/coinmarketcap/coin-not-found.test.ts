import { expect } from 'chai';
import { CoinNotFoundError, findCoinSummaryFromCmc } from '../../../../src';

describe('CoinNotFoundError', function () {
    it('Unknown coin is reported as not found', async function () {
        const error = await findCoinSummaryFromCmc({ coinOfficialName: 'invalidcoin573' }).catch((e) => e);
        expect(error).to.be.an.instanceOf(CoinNotFoundError);
    });
});
