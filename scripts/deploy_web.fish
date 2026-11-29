#!/usr/bin/env fish

# Review Workspace
# Production frontend deployment

# Always execute from the repository root.
cd (dirname (status filename))/..
or exit 1

set -l expected_url "https://tzxaoqdqvjqfytuhikfx.supabase.co"

echo "========================================"
echo " Review Workspace - Production deploy"
echo "========================================"

# Verify production configuration.
if test "$SUPABASE_URL" != "$expected_url"
    echo "ERROR: Incorrect production Supabase URL."
    echo "Expected: $expected_url"
    echo "Actual:   $SUPABASE_URL"
    exit 1
end

if not set -q SUPABASE_PUBLISHABLE_KEY[1]
    echo "ERROR: SUPABASE_PUBLISHABLE_KEY is not set."
    exit 1
end

if test -z "$SUPABASE_PUBLISHABLE_KEY"
    echo "ERROR: Supabase key is empty."
    exit 1
end

if not string match -q 'sb_publishable_*' -- "$SUPABASE_PUBLISHABLE_KEY"
    echo "ERROR: Expected a Supabase publishable key."
    exit 1
end

echo "Production URL verified."

# Confirm deployment.
read -l -P "Deploy to production? [y/N] " confirm

if not contains -- "$confirm" y Y
    echo "Deployment cancelled."
    exit 0
end

# Run static analysis.
echo ""
echo "[1/5] Running Flutter analysis..."

flutter analyze
or exit 1

# Run tests.
echo ""
echo "[2/5] Running Flutter tests..."

flutter test
or exit 1

# Compile the production website.
echo ""
echo "[3/5] Building Flutter website..."

flutter build web --release \
    --dart-define=SUPABASE_URL=$SUPABASE_URL \
    --dart-define=SUPABASE_PUBLISHABLE_KEY=$SUPABASE_PUBLISHABLE_KEY
or exit 1

# Prepare Vercel output.
echo ""
echo "[4/5] Preparing Vercel deployment..."

npx vercel build --prod
or exit 1

# Verify that Vercel contains the latest build.
cmp -s build/web/main.dart.js \
    .vercel/output/static/main.dart.js
or begin
    echo "ERROR: Vercel output differs from Flutter build."
    exit 1
end

echo ""
echo "Deployment size:"
du -sh .vercel/output

# Deploy only the prebuilt output.
echo ""
echo "[5/5] Deploying to Vercel..."

npx vercel deploy --prebuilt --prod
or exit 1

echo ""
echo "========================================"
echo " Deployment completed successfully"
echo " https://review-workspace.vercel.app"
echo "========================================"
