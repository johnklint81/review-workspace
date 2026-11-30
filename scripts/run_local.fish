#!/usr/bin/env fish
cd (dirname (status filename))/..; or exit 1
set -l config (npx supabase status -o env); or exit 1
set -l key (string match -r '^PUBLISHABLE_KEY="?([^" ]+)"?$' -- $config | tail -n 1)
if not string match -qr '^sb_publishable_[A-Za-z0-9_-]+$' -- "$key"
    echo 'Local publishable key not found. Start local Supabase and check status.' >&2
    exit 1
end
set -lx SUPABASE_URL http://127.0.0.1:54321
set -lx SUPABASE_PUBLISHABLE_KEY $key
flutter run -d chrome --dart-define=SUPABASE_URL=$SUPABASE_URL --dart-define=SUPABASE_PUBLISHABLE_KEY=$SUPABASE_PUBLISHABLE_KEY $argv
