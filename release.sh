#!/bin/zsh
# Builds a signed, notarized build/Cablecar.zip. Needs:
#   SIGN_IDENTITY  "Developer ID Application: ..." certificate name or team ID
#   NOTARY_KEY     path to an App Store Connect API key (.p8)
#   NOTARY_KEY_ID  that key's ID
#   NOTARY_ISSUER  issuer ID (team keys only)
set -e
cd "${0:A:h}"
: ${SIGN_IDENTITY:?} ${NOTARY_KEY:?} ${NOTARY_KEY_ID:?}
./build.sh
AUTH=(--key "$NOTARY_KEY" --key-id "$NOTARY_KEY_ID")
[[ -n $NOTARY_ISSUER ]] && AUTH+=(--issuer "$NOTARY_ISSUER")
xcrun notarytool submit build/Cablecar.zip $AUTH --wait --timeout 20m
xcrun stapler staple build/Cablecar.app
ditto -c -k --keepParent build/Cablecar.app build/Cablecar.zip
spctl --assess --type execute --verbose build/Cablecar.app
