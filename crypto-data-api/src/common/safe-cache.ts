import { Logger } from '@nestjs/common';

const logger = new Logger('Cache');

type Cache = {
    get: (key: string) => Promise<unknown>;
    set: (key: string, value: unknown, ttl: number) => Promise<unknown>;
};

/** A cache failure counts as a miss, so it can neither fail a request nor end the process. */
export const readCache = async <T>(cache: Cache, key: string): Promise<T | undefined> => {
    try {
        return ((await cache.get(key)) as T) ?? undefined;
    } catch (error) {
        logger.warn(`Could not read from the cache: ${error}`);
        return undefined;
    }
};

export const writeCache = async (cache: Cache, key: string, value: unknown, ttl: number): Promise<void> => {
    try {
        await cache.set(key, value, ttl);
    } catch (error) {
        logger.warn(`Could not write to the cache: ${error}`);
    }
};
