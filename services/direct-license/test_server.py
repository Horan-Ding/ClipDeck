from concurrent.futures import ThreadPoolExecutor
from threading import Barrier, Lock
import unittest

import tablestore as ots

from server import Failure, Licenses, TableStore


class IdentityFixture:
    def identify(self, token):
        if token not in ('apple-a', 'apple-b'):
            raise Failure(401, 'identity_unverified')
        return token[-1]


class TableClientFixture:
    def __init__(self):
        self.rows = {}
        self.lock = Lock()
        self.concurrent_reads = None
        self.before_update = None

    def get_row(self, table, key):
        with self.lock:
            previous = self.rows.get(key[0][1])
            record = ots.Row(key, list(previous.items())) if previous is not None else None
            barrier = self.concurrent_reads
        if barrier and previous is not None and previous.get('status') == 'unbound':
            barrier.wait(timeout=2)
        return None, record, None

    def put_row(self, table, row, condition):
        name = row.primary_key[0][1]
        with self.lock:
            if condition.row_existence_expectation == 'EXPECT_NOT_EXIST' and name in self.rows:
                raise ots.OTSServiceError(409, 'OTSConditionCheckFail', '')
            self.rows[name] = dict(row.attribute_columns)

    def update_row(self, table, row, condition):
        if self.before_update is not None:
            self.before_update()
        name = row.primary_key[0][1]
        predicate = condition.column_condition
        with self.lock:
            previous = self.rows.get(name)
            if previous is None or previous.get(predicate.column_name) != predicate.column_value:
                raise ots.OTSServiceError(409, 'OTSConditionCheckFail', '')
            self.rows[name] = previous | dict(row.attribute_columns['PUT'])

    def get_range(self, table, direction, start, end, columns_to_get, limit):
        with self.lock:
            names = sorted(name for name in self.rows if start[0][1] <= name < end[0][1])
            # Force the service to follow the provider's pagination after every result.
            records = [ots.Row([('license_id', name)],
                               [(key, self.rows[name][key]) for key in columns_to_get if key in self.rows[name]])
                       for name in names[:1]]
            page = [('license_id', names[1])] if len(names) > 1 else None
        return None, page, records, None


class LicenseTests(unittest.TestCase):
    def setUp(self):
        self.table = TableClientFixture()
        self.store = TableStore(self.table, 'DirectLicense')
        self.service = Licenses(IdentityFixture(), self.store, b'test secret', 'test admin')
        self.lic = self.service.dispatch('/admin/issue', {'order': '1001'}, 'test admin')

    def redeem(self, token):
        return self.service.dispatch('/v1/redeem', {'code': self.lic['code'], 'icloudToken': token})

    def restore(self, token):
        return self.service.dispatch('/v1/restore', {'icloudToken': token})

    def test_two_accounts_racing_get_one_binding_and_the_winner_can_retry(self):
        self.table.concurrent_reads = Barrier(2)

        def attempt(token):
            try:
                self.redeem(token)
                return token, 'active'
            except Failure as error:
                return token, error.code

        with ThreadPoolExecutor(2) as pool:
            results = dict(pool.map(attempt, ('apple-a', 'apple-b')))
        self.assertCountEqual(results.values(), ['active', 'bound_to_another_account'])
        for token, result in results.items():
            self.assertEqual(self.restore(token), {'active': result == 'active'})
        winner = next(token for token, result in results.items() if result == 'active')
        self.assertEqual(self.redeem(winner), {'active': True})

    def test_revoke_disables_both_redeem_and_restore(self):
        self.redeem('apple-a')
        self.service.dispatch('/admin/revoke', {'licenseId': self.lic['licenseId']}, 'test admin')
        self.assertEqual(self.restore('apple-a'), {'active': False})
        with self.assertRaises(Failure) as result:
            self.redeem('apple-a')
        self.assertEqual(result.exception.code, 'revoked')

    def test_account_lookup_before_binding_cannot_restore_and_retry_can_finish(self):
        def fail_update():
            self.assertEqual(self.restore('apple-a'), {'active': False})
            raise ots.OTSServiceError(500, 'OTSInternalServerError', 'test')

        self.table.before_update = fail_update
        with self.assertRaises(Failure) as result:
            self.redeem('apple-a')
        self.assertEqual(result.exception.status, 503)
        self.assertEqual(self.restore('apple-a'), {'active': False})
        self.table.before_update = None
        self.assertEqual(self.redeem('apple-a'), {'active': True})
        self.assertEqual(self.restore('apple-a'), {'active': True})

    def test_restore_skips_stale_lookup_rows_across_pages(self):
        account = self.service.digest('account', 'a')
        self.store.create(f'account-{account}:license-0', license_ref='license-0')
        self.assertEqual(self.redeem('apple-a'), {'active': True})
        self.assertEqual(self.restore('apple-a'), {'active': True})

    def test_public_service_redeems_and_restores_but_has_no_admin_routes(self):
        public = Licenses(IdentityFixture(), self.store, b'test secret', None)
        for path, body in (('/admin/issue', {'order': '1002'}),
                           ('/admin/revoke', {'licenseId': self.lic['licenseId']})):
            with self.assertRaises(Failure) as result:
                public.dispatch(path, body, 'test admin')
            self.assertEqual(result.exception.status, 404)
        self.assertEqual(public.dispatch('/v1/redeem', {'code': self.lic['code'], 'icloudToken': 'apple-a'}), {'active': True})
        self.assertEqual(public.dispatch('/v1/restore', {'icloudToken': 'apple-a'}), {'active': True})
        self.assertEqual(public.dispatch('/v1/restore', {'icloudToken': 'apple-b'}), {'active': False})

    def test_client_cannot_claim_an_account_or_use_admin_without_proof(self):
        with self.assertRaises(Failure) as result:
            self.service.dispatch('/v1/redeem', {'account': 'a', 'code': self.lic['code'], 'icloudToken': 'fake'})
        self.assertEqual(result.exception.code, 'identity_unverified')
        with self.assertRaises(Failure) as result:
            self.service.dispatch('/admin/issue', {'order': '1002'})
        self.assertEqual(result.exception.code, 'unauthorized')
        self.assertNotIn(self.lic['code'], repr(self.table.rows))
        self.assertEqual(self.restore('apple-a'), {'active': False})
