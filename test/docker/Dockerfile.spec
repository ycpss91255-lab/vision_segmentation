# Spec image for test/bats/repo: the base test-tools image (bats, just, yq,
# python3) plus PyYAML and jsonschema for script/lint/param_schema.sh.
# Installed in the image only, never on the host. TEST_TOOLS_IMAGE is passed
# by the root justfile (version pinned to .base/.version).
ARG TEST_TOOLS_IMAGE
# hadolint ignore=DL3006
FROM ${TEST_TOOLS_IMAGE}
# hadolint ignore=DL3018
RUN apk add --no-cache py3-yaml py3-jsonschema
