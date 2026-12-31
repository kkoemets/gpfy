import { readCache, writeCache } from './safe-cache';

describe('safe cache', () => {
    const broken = {
        get: () => Promise.reject(new Error('broken cache')),
        set: () => Promise.reject(new Error('broken cache')),
    };

    it('should treat a failing read as a miss', async () => {
        await expect(readCache(broken, 'key')).resolves.toBeUndefined();
    });

    it('should ignore a failing write', async () => {
        await expect(writeCache(broken, 'key', 'value', 1)).resolves.toBeUndefined();
    });

    it('should ignore a cache that throws synchronously', async () => {
        const throwing = {
            get: () => {
                throw new Error('broken cache');
            },
            set: () => {
                throw new Error('broken cache');
            },
        };
        await expect(readCache(throwing, 'key')).resolves.toBeUndefined();
        await expect(writeCache(throwing, 'key', 'value', 1)).resolves.toBeUndefined();
    });
});
