"""Issue or revoke a license from a trusted developer machine."""
import argparse
import getpass
import json
import urllib.error
import urllib.parse
import urllib.request

parser = argparse.ArgumentParser()
parser.add_argument('endpoint')
parser.add_argument('action', choices=['issue', 'revoke'])
parser.add_argument('value', help='Order reference for issue or licenseId for revoke')
args = parser.parse_args()
url = urllib.parse.urlsplit(args.endpoint)
if url.scheme != 'https' or not url.hostname or url.username or url.password or url.query or url.fragment:
    parser.error('An HTTPS function endpoint is required')
token = getpass.getpass('Admin token: ')
body = {'order' if args.action == 'issue' else 'licenseId': args.value}
request = urllib.request.Request(args.endpoint.rstrip('/') + '/admin/' + args.action,
                                 data=json.dumps(body).encode(),
                                 headers={'X-Xiaotie-Admin-Token': token, 'Content-Type': 'application/json'})
try:
    with urllib.request.urlopen(request, timeout=20) as result:
        print(json.dumps(json.load(result), indent=2))
except urllib.error.HTTPError as error:
    raise SystemExit(f'License request failed ({error.code})') from None
