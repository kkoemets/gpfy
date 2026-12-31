import { Injectable, NestMiddleware } from '@nestjs/common';
import { NextFunction, Request, Response } from 'express';

@Injectable()
export class QueryTrimMiddleware implements NestMiddleware {
    use(req: Request, res: Response, next: NextFunction) {
        const query = Object.fromEntries(
            Object.entries(req.query).map(([key, value]) => [key, value.toString().trim()]),
        );
        // Express 5 defines req.query as a getter, so it cannot be assigned.
        Object.defineProperty(req, 'query', { value: query, configurable: true, enumerable: true, writable: true });
        next();
    }
}
