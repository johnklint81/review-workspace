#!/usr/bin/env fish
cd (dirname (status filename))/..; or exit 1
set -l expected https://tzxaoqdqvjqfytuhikfx.supabase.co
if test "$SUPABASE_URL" != "$expected"
    echo 'Refusing build: configure the exact production Supabase URL.' >&2
    exit 1
end
if not string match -qr '^sb_publishable_[A-Za-z0-9_-]+$' -- "$SUPABASE_PUBLISHABLE_KEY"
    echo 'Refusing build: a production publishable key is required.' >&2
    exit 1
end
# Verify the key against the hosted project without printing it.
# Auth settings is a read-only endpoint.
curl --fail --silent --show-error --max-time 20 -H "apikey: $SUPABASE_PUBLISHABLE_KEY" "$expected/auth/v1/settings" >/dev/null; or exit 1
flutter build web --release --dart-define=SUPABASE_URL=$expected --dart-define=SUPABASE_PUBLISHABLE_KEY=$SUPABASE_PUBLISHABLE_KEY; or exit 1
echo 'Production build completed in build/web. No deployment performed.'
