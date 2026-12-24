"""XiaoTie direct distribution license service (FC web function)."""
import hashlib
import hmac
import json
import os
import re
import secrets
import urllib.error
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import tablestore as ots
from tablestore.credentials import StaticCredentialsProvider


class Failure(Exception):
    def __init__(self, status, code, diagnostic=None):
        self.status = status
        self.code = code
        self.diagnostic = diagnostic


class CloudKitIdentity:
    host = 'https://api.apple-cloudkit.com'

    def __init__(self):
        container = os.environ['XIAOTIE_CK_CONTAINER']
        environment = os.environ['XIAOTIE_CK_ENVIRONMENT']
        if not re.fullmatch(r'iCloud\.[a-zA-Z0-9.-]+', container) or environment not in ('development', 'production'):
            raise ValueError('Invalid CloudKit configuration')
        self.url = f'{self.host}/database/1/{container}/{environment}/public/users/current'
        self.api_token = os.environ['XIAOTIE_CK_API_TOKEN']
        self.origin = os.environ.get('XIAOTIE_CK_ORIGIN', 'https://license.jisuibenxin.com')

    def identify(self, token):
        query = urllib.parse.urlencode({'ckAPIToken': self.api_token, 'ckWebAuthToken': token})
        # CloudKit validates Origin even for a server-side lookup with a native web auth token.
        headers = {'Accept': 'application/json', 'Origin': self.origin}
        request = urllib.request.Request(self.url + '?' + query, headers=headers)
        try:
            with urllib.request.urlopen(request, timeout=5) as reply:
                result = json.load(reply)
        except urllib.error.HTTPError as error:
            if error.code in (400, 401, 403):
                raise Failure(401, 'identity_unverified', 'cloudkit_identity') from None
            print(f'CloudKit identity request failed with HTTP {error.code}', flush=True)
            raise Failure(503, 'service_unavailable', 'cloudkit_identity') from None
        except (OSError, ValueError) as error:
            print(f'CloudKit identity request failed: {type(error).__name__}', flush=True)
            raise Failure(503, 'service_unavailable', 'cloudkit_identity') from None
        if not isinstance(result, dict):
            raise Failure(503, 'service_unavailable', 'cloudkit_identity')
        if result.get('serverErrorCode'):
            if result['serverErrorCode'] in ('AUTHENTICATION_REQUIRED', 'AUTHENTICATION_FAILED', 'NOT_AUTHENTICATED', 'ACCESS_DENIED'):
                raise Failure(401, 'identity_unverified', 'cloudkit_identity')
            raise Failure(503, 'service_unavailable', 'cloudkit_identity')
        value = result.get('userRecordName')
        if not isinstance(value, str) or not value:
            raise Failure(401, 'identity_unverified', 'cloudkit_identity')
        return value


class TableStore:
    def __init__(self, client, table):
        self.client = client
        self.table = table

    @staticmethod
    def key(value):
        return [('license_id', value)]

    def read(self, operation, *args, **kwargs):
        try:
            return operation(self.table, *args, **kwargs)
        except Exception as error:
            if isinstance(error, ots.OTSServiceError):
                code = error.get_error_code()
            else:
                reason = getattr(error, 'reason', None)
                code = type(error).__name__
                if isinstance(reason, Exception):
                    code += '_' + type(reason).__name__
            if not re.fullmatch(r'[A-Za-z0-9_]+', code):
                code = 'unrecognized'
            diagnostic = f'tablestore_{operation.__name__}_{code}'
            print(diagnostic, flush=True)
            raise Failure(503, 'service_unavailable', diagnostic) from None

    def conditional_write(self, operation, row, condition):
        try:
            operation(self.table, row, condition)
            return True
        except ots.OTSServiceError as error:
            if error.get_error_code() == 'OTSConditionCheckFail':
                return False
            raise Failure(503, 'service_unavailable') from None
        except ots.OTSError:
            raise Failure(503, 'service_unavailable') from None

    def create(self, name, **fields):
        row = ots.Row(self.key(name), list(fields.items()) + [('revision', 1)])
        condition = ots.Condition(ots.RowExistenceExpectation.EXPECT_NOT_EXIST)
        return self.conditional_write(self.client.put_row, row, condition)

    def lookup(self, name):
        _, row, _ = self.read(self.client.get_row, self.key(name))
        if row is None:
            return None
        return {column[0]: column[1] for column in row.attribute_columns}

    def update(self, name, revision, **fields):
        row = ots.Row(self.key(name), {'PUT': list(fields.items()) + [('revision', revision + 1)]})
        current = ots.SingleColumnCondition('revision', revision, ots.ComparatorType.EQUAL, pass_if_missing=False)
        condition = ots.Condition(ots.RowExistenceExpectation.EXPECT_EXIST, current)
        return self.conditional_write(self.client.update_row, row, condition)

    def bind(self, name, revision, account):
        # Publish the account lookup first. Restore always checks the primary license row,
        # so a failed or losing bind cannot grant access even if its lookup row remains.
        self.create(f'account-{account}:{name}', license_ref=name)
        return self.update(name, revision, status='active', account=account)

    def has_active_license(self, account):
        start, end = self.key(f'account-{account}:'), self.key(f'account-{account};')
        while start is not None:
            _, start, rows, _ = self.read(self.client.get_range, ots.Direction.FORWARD, start, end,
                                          columns_to_get=['license_ref'], limit=32)
            for row in rows:
                if not row.attribute_columns:
                    continue
                license_ref = row.attribute_columns[0][1]
                license_row = self.lookup(license_ref)
                if license_row and license_row['status'] == 'active' and license_row.get('account') == account:
                    return True
        return False


class Licenses:
    def __init__(self, identity, store, secret, admin_token):
        self.identity = identity
        self.store = store
        self.secret = secret
        self.admin_token = admin_token

    def digest(self, label, value):
        return hmac.new(self.secret, (label + ':' + value).encode(), hashlib.sha256).hexdigest()

    def record_name(self, code):
        if not isinstance(code, str) or not re.fullmatch(r'XT(?:-[A-F0-9]{8}){4}', code.strip().upper(), re.ASCII):
            raise Failure(400, 'invalid_code')
        return 'license-' + self.digest('code', code.strip().upper())

    def issue(self, order):
        if not isinstance(order, str) or not re.fullmatch(r'[a-zA-Z0-9._-]{1,80}', order):
            raise Failure(400, 'invalid_order')
        raw = secrets.token_hex(16).upper()
        code = 'XT-' + '-'.join(raw[i:i + 8] for i in range(0, len(raw), 8))
        name = self.record_name(code)
        if not self.store.create(name, order=order, status='unbound'):
            raise Failure(409, 'try_again')
        return {'code': code, 'licenseId': name, 'order': order}

    def account(self, data):
        token = data.get('icloudToken')
        if not isinstance(token, str) or not 1 <= len(token) <= 3072:
            raise Failure(401, 'identity_unverified')
        return self.digest('account', self.identity.identify(token))

    def redeem(self, data):
        name = self.record_name(data.get('code'))
        account = self.account(data)
        for _ in range(3):
            record = self.store.lookup(name)
            if not record:
                raise Failure(404, 'invalid_code')
            status = record['status']
            if status == 'active':
                if record['account'] == account:
                    return {'active': True}
                raise Failure(409, 'bound_to_another_account')
            if status != 'unbound':
                raise Failure(403, 'revoked')
            if self.store.bind(name, record['revision'], account):
                return {'active': True}
        raise Failure(409, 'try_again')

    def revoke(self, name):
        if not isinstance(name, str) or not re.fullmatch(r'license-[0-9a-f]{64}', name):
            raise Failure(400, 'invalid_license')
        for _ in range(3):
            record = self.store.lookup(name)
            if not record:
                raise Failure(404, 'invalid_license')
            if record['status'] == 'revoked':
                return {'revoked': True}
            if self.store.update(name, record['revision'], status='revoked'):
                return {'revoked': True}
        raise Failure(409, 'try_again')

    def dispatch(self, path, data, admin_token=''):
        if path == '/v1/redeem':
            return self.redeem(data)
        if path == '/v1/restore':
            return {'active': self.store.has_active_license(self.account(data))}
        if self.admin_token is not None and path in ('/admin/issue', '/admin/revoke'):
            if not hmac.compare_digest(admin_token.encode(), self.admin_token.encode()):
                raise Failure(401, 'unauthorized')
            return self.issue(data.get('order')) if path == '/admin/issue' else self.revoke(data.get('licenseId'))
        raise Failure(404, 'not_found')


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *_args):
        pass

    def respond(self, status, result):
        data = json.dumps(result).encode()
        self.send_response(status)
        self.send_header('Content-Type', 'application/json')
        self.send_header('Cache-Control', 'no-store')
        self.send_header('Content-Length', str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        if self.path != '/healthz':
            self.respond(404, {'error': 'not_found'})
        elif self.server.licenses is None:
            self.respond(503, {'ok': False, 'error': 'not_configured'})
        else:
            self.respond(200, {'ok': True})

    def do_POST(self):
        try:
            if self.server.licenses is None:
                raise Failure(503, 'not_configured')
            self.connection.settimeout(5)
            if self.headers.get_content_type() != 'application/json':
                raise Failure(415, 'expected_json')
            length = int(self.headers.get('Content-Length', '0'))
            if not 0 < length <= 4096:
                raise Failure(400, 'invalid_request')
            data = json.loads(self.rfile.read(length))
            if not isinstance(data, dict):
                raise Failure(400, 'invalid_request')
            reply = self.server.licenses.dispatch(self.path, data, self.headers.get('X-Xiaotie-Admin-Token', ''))
        except Failure as error:
            payload = {'error': error.code}
            if (error.diagnostic and os.environ.get('XIAOTIE_CK_ENVIRONMENT') == 'development'
                    and os.environ.get('XIAOTIE_DEV_DIAGNOSTICS') == '1'):
                payload['diagnostic'] = error.diagnostic
            self.respond(error.status, payload)
        except (OSError, ValueError):
            self.respond(400, {'error': 'invalid_request'})
        except Exception as error:
            # Keep credentials and Apple response bodies out of the FC logs.
            diagnostic = 'unexpected_' + type(error).__name__
            print(diagnostic, flush=True)
            payload = {'error': 'service_unavailable'}
            if (os.environ.get('XIAOTIE_CK_ENVIRONMENT') == 'development'
                    and os.environ.get('XIAOTIE_DEV_DIAGNOSTICS') == '1'):
                payload['diagnostic'] = diagnostic
            self.respond(503, payload)
        else:
            self.respond(200, reply)


if __name__ == '__main__':
    server = ThreadingHTTPServer(('0.0.0.0', int(os.environ.get('PORT', '9000'))), Handler)
    try:
        secret = bytes.fromhex(os.environ['XIAOTIE_LICENSE_HMAC_KEY'])
        mode = os.environ.get('XIAOTIE_LICENSE_MODE', 'signed')
        if mode not in ('signed', 'public'):
            raise ValueError('Invalid license function mode')
        admin_token = os.environ['XIAOTIE_LICENSE_ADMIN_TOKEN'] if mode == 'signed' else None
        if len(secret) < 32 or (admin_token is not None and len(admin_token) < 32):
            raise ValueError('License secrets must have at least 32 bytes of random input')
        instance = os.environ['XIAOTIE_OTS_INSTANCE']
        endpoint = os.environ['XIAOTIE_OTS_ENDPOINT']
        table = os.environ['XIAOTIE_OTS_TABLE']
        credentials = StaticCredentialsProvider(os.environ['ALIBABA_CLOUD_ACCESS_KEY_ID'],
                                                os.environ['ALIBABA_CLOUD_ACCESS_KEY_SECRET'],
                                                os.environ['ALIBABA_CLOUD_SECURITY_TOKEN'])
        client = ots.OTSClient(endpoint, instance_name=instance, credentials_provider=credentials,
                               socket_timeout=3, retry_policy=ots.NoRetryPolicy(), region='cn-hongkong')
        server.licenses = Licenses(CloudKitIdentity(), TableStore(client, table), secret, admin_token)
    except KeyError:
        # Accept health probes while the newly deployed function awaits credentials.
        # No authorization operations are available in this state.
        server.licenses = None
        print('License service awaiting configuration', flush=True)
    server.serve_forever()
