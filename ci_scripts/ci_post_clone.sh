#!/bin/sh
# Xcode Cloud runs this after cloning the repository, before it builds.
set -e

cd "$CI_PRIMARY_REPOSITORY_PATH"

# The frameworks are not in the repository. -e stops the build on a failed download.
sh -e ./downloadFrameworks.sh

# The last assignment in an xcconfig file wins.
printf '\nDEVELOPMENT_TEAM = %s\n' "$CI_TEAM_ID" >> Signing.xcconfig
