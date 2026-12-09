ARG TEST_TOOLS_IMAGE
# hadolint ignore=DL3006
FROM ${TEST_TOOLS_IMAGE}
# hadolint ignore=DL3018
RUN apk add --no-cache py3-yaml py3-jsonschema
