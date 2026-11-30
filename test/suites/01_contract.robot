*** Settings ***
Documentation     Contract suite: the checked-in compose files are rendered and
...               started unchanged (only project, ports, secrets and names
...               isolated). Verifies R6 (base publishes nothing, backend is
...               internal), the health contract, and the real HTTP surface.
Library           Process
Library           OperatingSystem
Library           String
Resource          ../resources/stack.resource
Suite Setup       Start Test Stack
Suite Teardown    Collect Logs And Stop

*** Variables ***
${PROJECT}          netbox-robot-contract
${HTTP_PORT}        18000
${SUITE_DIR}        ${CURDIR}
${TEST_DIR}         ${SUITE_DIR}${/}..
${ROOT}             ${TEST_DIR}${/}..
${OVERLAY}          ${ROOT}${/}compose.dev.yml
${FIXTURE_DIR}      ${TEST_DIR}${/}fixtures${/}db-seed
${FIXTURE}          ${FIXTURE_DIR}${/}netbox.dump
${SECRET_KEY}       contract-suite-only-secret-key-0123456789-0123456789-0123456789
${PEPPER}           contract-suite-api-token-pepper-0123456789-0123456789
${DB_PASSWORD}      contract-suite-db-password
${REDIS_PASSWORD}   contract-suite-queue-password
${REDIS_CACHE_PASSWORD}    contract-suite-cache-password

*** Test Cases ***
Base Compose Publishes No Ports
    [Documentation]    R6: the committed base file is ingress-agnostic.
    ${result}=    Run Compose Base    ${PROJECT}    config    --format    json
    Check Process Succeeded    ${result}
    Should Not Contain    ${result.stdout}    "published"

Backend Network Is Internal
    [Documentation]    Database and caches have no route to the internet.
    ${result}=    Run Compose Base    ${PROJECT}    config    --format    json
    Check Process Succeeded    ${result}
    Should Contain    ${result.stdout}    "backend"
    Should Contain    ${result.stdout}    "internal": true

Dev Overlay Publishes Only Loopback
    [Documentation]    The dev overlay is the local publish path and binds the
    ...    loopback address by default.
    ${result}=    Run Compose    ${PROJECT}    ${OVERLAY}    config    --format    json
    Check Process Succeeded    ${result}
    Should Contain    ${result.stdout}    "host_ip": "127.0.0.1"
    Should Contain    ${result.stdout}    "published": "${HTTP_PORT}"

Stack Starts Healthy
    [Documentation]    up -d --wait returns only when every healthcheck passes.
    ${result}=    Run Compose    ${PROJECT}    ${OVERLAY}    up    -d    --wait
    Check Process Succeeded    ${result}
    ${ps}=    Run Compose    ${PROJECT}    ${OVERLAY}    ps    --format    {{.Service}} {{.Health}}
    Check Process Succeeded    ${ps}
    Should Contain    ${ps.stdout}    netbox healthy
    Should Contain    ${ps.stdout}    netbox-worker healthy
    Should Contain    ${ps.stdout}    postgres healthy
    Should Contain    ${ps.stdout}    redis healthy
    Should Contain    ${ps.stdout}    redis-cache healthy

NetBox Serves Login Page
    [Documentation]    The real HTTP surface answers with the NetBox app.
    ${body}=    Run Process    curl    -sS    http://127.0.0.1:${HTTP_PORT}/login/
    Check Process Succeeded    ${body}
    Should Contain    ${body.stdout}    NetBox
    ${status}=    Run Process    curl    -sS    -f    -o    /dev/null    http://127.0.0.1:${HTTP_PORT}/login/
    Check Process Succeeded    ${status}

Migrations Are Already Applied
    [Documentation]    The fixture carried every migration, so the entrypoint
    ...    skipped the slow path (migrate --check exits 0).
    ${result}=    Run Compose    ${PROJECT}    ${OVERLAY}    exec    -T    netbox
    ...    /opt/netbox/netbox/manage.py    migrate    --check
    Check Process Succeeded    ${result}

*** Keywords ***
Start Test Stack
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
    Set Environment Variable    NETBOX_BIND_ADDR    127.0.0.1
    Set Environment Variable    NETBOX_HTTP_PORT    ${HTTP_PORT}
    Stop Test Stack
    File Should Exist    ${FIXTURE}
    ...    msg=Missing ${FIXTURE}. Run test/test.sh test/bootstrap/01_migrate.robot once per image version.
    ${db}=    Run Compose    ${PROJECT}    ${OVERLAY}    up    -d    --wait    postgres    redis    redis-cache
    Check Process Succeeded    ${db}
    Seed Database    ${PROJECT}    ${OVERLAY}    ${FIXTURE}

Stop Test Stack
    Run Compose    ${PROJECT}    ${OVERLAY}    down    -v    --remove-orphans

Collect Logs And Stop
    Dump Logs    ${PROJECT}    ${OVERLAY}
    Stop Test Stack
