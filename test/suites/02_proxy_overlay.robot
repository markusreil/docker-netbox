*** Settings ***
Documentation     Proxy overlay suite: the checked-in compose.proxy.yml is
...               rendered, never started. Verifies the required-hostname
...               contract, the caddy labels, the CSRF origin, and the external
...               ingress network reference.
Library           Process
Library           OperatingSystem
Library           String
Resource          ../resources/stack.resource
Suite Setup       Set Suite Environment

*** Variables ***
${PROJECT}          netbox-robot-proxy
${HOSTNAME}         netbox.test
${INGRESS}          netbox-robot-web-proxy
${SUITE_DIR}        ${CURDIR}
${TEST_DIR}         ${SUITE_DIR}${/}..
${ROOT}             ${TEST_DIR}${/}..
${BASE}             ${ROOT}${/}compose.yml
${OVERLAY}          ${ROOT}${/}compose.proxy.yml
${SECRET_KEY}       proxy-suite-only-secret-key-0123456789-0123456789-0123456789
${PEPPER}           proxy-suite-api-token-pepper-0123456789-0123456789
${DB_PASSWORD}      proxy-suite-db-password
${REDIS_PASSWORD}   proxy-suite-queue-password
${REDIS_CACHE_PASSWORD}    proxy-suite-cache-password

*** Test Cases ***
Hostname Is Required
    [Documentation]    R5: selecting the overlay without NETBOX_HOSTNAME fails
    ...    fast instead of generating a site named "".
    Set Environment Variable    NETBOX_HOSTNAME    ${EMPTY}
    ${result}=    Run Compose    ${PROJECT}    ${OVERLAY}    config    -q
    Should Not Be Equal As Integers    ${result.rc}    0
    Should Contain    ${result.stderr}    NETBOX_HOSTNAME

Overlay Renders Labels And External Network
    [Documentation]    With a hostname the overlay adds the ingress labels,
    ...    the CSRF origin and the external web-proxy reference.
    Set Environment Variable    NETBOX_HOSTNAME    ${HOSTNAME}
    ${result}=    Run Compose    ${PROJECT}    ${OVERLAY}    config    --format    json
    Check Process Succeeded    ${result}
    Should Contain    ${result.stdout}    caddy.reverse_proxy
    Should Contain    ${result.stdout}    "https://${HOSTNAME}"
    Should Contain    ${result.stdout}    ${INGRESS}

*** Keywords ***
Set Suite Environment
    Set Environment Variable    COMPOSE_PROJECT_NAME    ${PROJECT}
    Set Environment Variable    SECRET_KEY    ${SECRET_KEY}
    Set Environment Variable    API_TOKEN_PEPPER_1    ${PEPPER}
    Set Environment Variable    DB_PASSWORD    ${DB_PASSWORD}
    Set Environment Variable    REDIS_PASSWORD    ${REDIS_PASSWORD}
    Set Environment Variable    REDIS_CACHE_PASSWORD    ${REDIS_CACHE_PASSWORD}
    Set Environment Variable    DB_NAME    netbox
    Set Environment Variable    DB_USER    netbox
    Set Environment Variable    ALLOWED_HOSTS    *
    Set Environment Variable    TZ    UTC
    Set Environment Variable    GRANIAN_WORKERS    1
    Set Environment Variable    SKIP_SUPERUSER    true
    Set Environment Variable    SUPERUSER_NAME    admin
    Set Environment Variable    SUPERUSER_EMAIL    admin@example.com
    Set Environment Variable    SUPERUSER_PASSWORD    ${EMPTY}
    Set Environment Variable    NETBOX_TLS    internal
    Set Environment Variable    WEB_PROXY_NETWORK    ${INGRESS}
