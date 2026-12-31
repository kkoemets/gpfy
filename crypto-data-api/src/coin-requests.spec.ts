import { INestApplication } from '@nestjs/common';
import { CACHE_MANAGER } from '@nestjs/cache-manager';
import { Test } from '@nestjs/testing';
import * as request from 'supertest';
import * as cryptoData from 'crypto-data';
import { BagModule } from './bag/bag.module';
import { DataModule } from './data/data.module';

jest.mock('crypto-data', () => {
    class CoinNotFoundError extends Error {}
    return { CoinNotFoundError, findCoinSummaryFromCmc: jest.fn() };
});

const findCoinSummary = cryptoData.findCoinSummaryFromCmc as jest.Mock;
const summary = { coinName: 'Bitcoin', price: '100', rank: '1' };

describe('coin requests', () => {
    let app: INestApplication;
    const unhandledRejection = jest.fn();

    const start = async (cache?: object) => {
        let builder = Test.createTestingModule({ imports: [DataModule, BagModule] });
        if (cache) {
            builder = builder.overrideProvider(CACHE_MANAGER).useValue(cache);
        }
        app = (await builder.compile()).createNestApplication();
        await app.init();
        return app.getHttpServer();
    };

    beforeEach(() => {
        findCoinSummary.mockReset().mockResolvedValue(summary);
        unhandledRejection.mockReset();
        process.on('unhandledRejection', unhandledRejection);
    });

    afterEach(async () => {
        await new Promise((resolve) => setImmediate(resolve));
        process.off('unhandledRejection', unhandledRejection);
        await app.close();
        expect(unhandledRejection).not.toHaveBeenCalled();
    });

    it.each(['', '?coinFullName=', '?coinFullName=%20', '?other=1'])(
        'should answer 400 to a summary request without a coin: "%s"',
        async (query) => {
            await request(await start())
                .get(`/bot/contract/summary${query}`)
                .expect(400);
            expect(findCoinSummary).not.toHaveBeenCalled();
        },
    );

    it.each([undefined, {}, { query: 'bitcoin' }, { query: [] }, { query: [null] }, { query: [{ amount: '1' }] }])(
        'should answer 400 to a bag request without a coin: %j',
        async (body) => {
            await request(await start())
                .post('/bag/calculate')
                .send(body)
                .expect(400);
            expect(findCoinSummary).not.toHaveBeenCalled();
        },
    );

    it('should answer with a summary and use the real cache', async () => {
        const server = await start();
        await request(server).get('/bot/contract/summary?coinFullName=bitcoin').expect(200);
        await request(server)
            .post('/bag/calculate')
            .send({ query: [{ coinFullName: 'bitcoin', amount: '0.1' }] })
            .expect(201);
    });

    it('should keep working when the cache fails', async () => {
        const server = await start({
            get: () => Promise.reject(new Error('broken cache')),
            set: () => Promise.reject(new Error('broken cache')),
        });
        await request(server).get('/bot/contract/summary?coinFullName=bitcoin').expect(200);
        await request(server)
            .post('/bag/calculate')
            .send({ query: [{ coinFullName: 'bitcoin', amount: '0.1' }] })
            .expect(201);
    });

    it('should tell an unknown coin from an upstream error', async () => {
        const server = await start();
        findCoinSummary.mockRejectedValueOnce(new cryptoData.CoinNotFoundError('nope'));
        await request(server).get('/bot/contract/summary?coinFullName=nope').expect(404);
        findCoinSummary.mockRejectedValueOnce(new Error('upstream'));
        await request(server).get('/bot/contract/summary?coinFullName=bitcoin').expect(500);
    });
});
