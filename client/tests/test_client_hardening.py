import logging
import os
import sys
import unittest
from pathlib import Path
from unittest.mock import Mock, patch

from aiohttp import ClientResponseError, web
from aiohttp.test_utils import TestServer
from pymongo import MongoClient

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'src'))

# Import the real code without opening a database connection or using credentials.
with patch.dict(os.environ, {
    'TELEGRAM_BOT_TOKEN': '123:TEST',
    'CRYPTO_DATA_API_SERVER_HOST': 'http://localhost',
    'CRYPTO_DATA_API_SERVER_PORT': '3001',
    'DB_HOST': 'localhost',
    'DB_PORT': '27017',
    'DB_USER': 'test',
    'DB_PASSWORD': 'test',
}), patch('pymongo.MongoClient'):
    import crypto_data_client
    import run_telegram_bot
    import user_service
    from bag_service import BagService


class CryptoDataClientTest(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.queries = []

        async def summary(request):
            self.queries.append(dict(request.query))
            status = {'nope': 404, 'upstream-error': 500}.get(request.query['coinFullName'])
            if status:
                return web.json_response({'statusCode': status}, status=status)
            return web.json_response({'summaryText': 'ok'})

        app = web.Application()
        app.router.add_get('/bot/contract/summary', summary)
        server = TestServer(app)
        await server.start_server()
        self.addAsyncCleanup(server.close)
        patcher = patch.object(crypto_data_client, 'SERVER_URL', str(server.make_url('')).rstrip('/'))
        patcher.start()
        self.addCleanup(patcher.stop)

    async def test_coin_name_cannot_change_the_query(self):
        for name in ['bitcoin', 'a&coinFullName=b', 'a#b', 'a b+c%20/../?x=1']:
            with self.subTest(name=name):
                self.queries.clear()
                await crypto_data_client.CryptoDataClient().get_coin_summary(name)
                self.assertEqual([{'coinFullName': name}], self.queries)

    async def test_unknown_coin_is_not_added_to_the_bag(self):
        users = Mock()
        bags = BagService(users, crypto_data_client.CryptoDataClient())

        reply = await bags.add_coin({'id': 1}, Mock(args=['nope', '1']), Mock())

        self.assertIn('Unknown coin', reply)
        users.add_to_bag.assert_not_called()

    async def test_upstream_error_is_not_reported_as_an_unknown_coin(self):
        users = Mock()
        bags = BagService(users, crypto_data_client.CryptoDataClient())

        with self.assertRaises(ClientResponseError):
            await bags.add_coin({'id': 1}, Mock(args=['upstream-error', '1']), Mock())

        users.add_to_bag.assert_not_called()


class CredentialsTest(unittest.TestCase):
    def test_database_credentials_may_contain_uri_characters(self):
        password = 'p@ss:w/rd%?#'
        with patch.object(user_service, 'MongoClient', side_effect=lambda **kw: MongoClient(connect=False, **kw)), \
                patch.object(user_service, 'DB_PASSWORD', password):
            client = user_service.UserService().client
        self.addCleanup(client.close)
        self.assertEqual(password, client.options.pool_options._credentials.password)

    def test_http_client_does_not_log_urls_with_the_bot_token(self):
        self.assertIsNotNone(run_telegram_bot)
        self.assertFalse(logging.getLogger('httpx').isEnabledFor(logging.INFO))


if __name__ == '__main__':
    unittest.main()
