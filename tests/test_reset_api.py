import os
import getpass
import requests

URL = "http://127.0.0.1:54321"
PROJECT = "11111111-1111-4111-8111-111111111111"
KEY = os.environ.get("SUPABASE_PUBLISHABLE_KEY", "")

if not KEY:
    raise SystemExit("Local publishable key is missing.")

if os.environ.get("SUPABASE_URL") != URL:
    raise SystemExit("Safety check: local Supabase required.")

FUNCTION = f"{URL}/functions/v1/create-review-backup"
passed = 0


def login(email):
    password = getpass.getpass(f"Password for {email}: ")
    response = requests.post(
        f"{URL}/auth/v1/token?grant_type=password",
        headers={"apikey": KEY},
        json={"email": email, "password": password},
        timeout=30,
    )
    response.raise_for_status()
    return response.json()["access_token"]


def headers(token=None):
    result = {"apikey": KEY}
    if token:
        result["Authorization"] = f"Bearer {token}"
    return result


def invoke(token, body):
    return requests.post(
        FUNCTION,
        headers=headers(token),
        json=body,
        timeout=60,
    )


def check(name, response, expected):
    global passed
    if response.status_code not in expected:
        raise AssertionError(
            f"FAIL: {name}: HTTP {response.status_code}"
        )
    passed += 1
    print(f"PASS: {name} (HTTP {response.status_code})")


admin = login("admin@example.com")
reviewer = login("reviewer@example.com")

reset = {
    "project_id": PROJECT,
    "action": "reset",
    "confirmation": "RESET PROJECT",
}

check(
    "Unauthenticated reset denied",
    invoke(None, reset),
    [401, 403],
)

check(
    "Reviewer reset denied",
    invoke(reviewer, reset),
    [403],
)

check(
    "Reviewer backup denied",
    invoke(reviewer, {"project_id": PROJECT}),
    [403],
)

check(
    "Incorrect confirmation denied",
    invoke(admin, {**reset, "confirmation": "WRONG"}),
    [400],
)

check(
    "Missing confirmation denied",
    invoke(admin, {
        "project_id": PROJECT,
        "action": "reset",
    }),
    [400],
)

check(
    "Unrelated project reset denied",
    invoke(admin, {
        **reset,
        "project_id": "99999999-9999-4999-8999-999999999999",
    }),
    [403],
)

backup = invoke(admin, {"project_id": PROJECT})

check(
    "Administrator backup succeeds",
    backup,
    [200],
)

data = backup.json()
assert data["protected"] is True
assert data["backup_version"] == 6

path = f"{PROJECT}/{data['filename']}"

storage_url = (
    f"{URL}/storage/v1/object/authenticated/"
    f"review-backups/{path}"
)

for name, token in [
    ("Administrator", admin),
    ("Reviewer", reviewer),
]:
    response = requests.get(
        storage_url,
        headers=headers(token),
        timeout=30,
    )
    check(
        f"{name} direct backup download denied",
        response,
        [400, 401, 403, 404],
    )

print(f"\n{passed}/9 HTTP assertions passed.")
