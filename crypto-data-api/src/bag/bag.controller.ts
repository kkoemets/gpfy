import { BadRequestException, Controller, Post, Req } from '@nestjs/common';
import { BagService } from './bag.service';

@Controller()
export class BagController {
    constructor(private bg: BagService) {}

    @Post('/bag/calculate')
    async findBagSummary(@Req() request): Promise<{ bagSummary: string }> {
        const query = request.body?.query;
        if (!Array.isArray(query) || query.length === 0) {
            throw new BadRequestException('query must be a list of coins');
        }

        return await this.bg.findBagSummary(
            query.map((e) => {
                if (typeof e?.coinFullName !== 'string' || !e.coinFullName.trim()) {
                    throw new BadRequestException('coinFullName is required');
                }
                return { amount: Number(e.amount), coinOfficialName: e.coinFullName };
            }),
        );
    }
}
