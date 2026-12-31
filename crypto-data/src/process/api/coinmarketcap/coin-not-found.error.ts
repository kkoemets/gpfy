export class CoinNotFoundError extends Error {
    constructor(coinOfficialName: string) {
        super(`Coin not found: ${coinOfficialName}`);
        this.name = 'CoinNotFoundError';
    }
}
