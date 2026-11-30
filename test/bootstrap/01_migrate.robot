*** Settings ***
Documentation     Bootstrap suite, run manually and excluded from the standard
...               test/test.sh run: boots the stack on a clean database volume
...               so every migration runs once, probes the login page, and
...               exports a custom-format pg_dump fixture. The other suites
...               restore that fixture instead of re-running migrations.
...               Usage: test/test.sh test/bootstrap/01_migrate.robot
Library           Process
Library           OperatingSystem
Library           String
Resource          ../resources/stack.resource
Suite Setup       Start Bootstrap Stack
Suite Teardown    Collect Logs And Stop

*** Variables ***
${PROJECT}          netbox-robot-bootstrap
${HTTP_PORT}        18010
${SUITE_DIR}        ${CURDIR}
${TEST_DIR}         ${SUITE_DIR}${/}..
${ROOT}             ${TEST_DIR}${/}..
${OVERLAY}          ${ROOT}${/}compose.dev.yml
${FIXTURE_DIR}      ${TEST_DIR}${/}fixtures${/}db-seed
${FIXTURE}          ${FIXTURE_DIR}${/}netbox.dump
${SECRET_KEY}       bootstrap-suite-secret-key-0123456789-0123456789-0123456789
${PEPPER}           bootstrap-suite-api-token-pepper-0123456789-0123456789
${DB_PASSWORD}      bootstrap-suite-db-password
${REDIS_PASSWORD}   bootstrap-suite-queue-password
${REDIS_CACHE_PASSWORD}    bootstrap-suite-cache-password

*** Test Cases ***
Clean Database Boots Through Every Migration
    [Documentation]    The slow path: a fresh postgres volume makes the image
    ...    entrypoint apply the whole migration set, then the app answers.
    ${result}=    Run Compose    ${PROJECT}    ${OVERLAY}    up    -d    --wait
    Check Process Succeeded    ${result}
    ${body}=    Run Process    curl    -sS    http://127.0.0.1:${HTTP_PORT}/login/
    Check Process Succeeded    ${body}
    Should Contain    ${body.stdout}    NetBox
    ${check}=    Run Compose    ${PROJECT}    ${OVERLAY}    exec    -T    netbox
    ...    /opt/netbox/netbox/manage.py    migrate    --check
    Check Process Succeeded    ${check}

Export Database Fixture
    [Documentation]    The dump is the standard suites' starting state.
    Create Directory    ${FIXTURE_DIR}
    Dump Database    ${PROJECT}    ${OVERLAY}    ${FIXTURE}
    File Should Exist    ${FIXTURE}
    File Should Not Be Empty    ${FIXTURE}

*** Keywords ***
Start Bootstrap Stack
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
    Stop Bootstrap Stack

Stop Bootstrap Stack
    Run Compose    ${PROJECT}    ${OVERLAY}    down    -v    --remove-orphans

Collect Logs And Stop
    Dump Logs    ${PROJECT}    ${OVERLAY}
    Stop Bootstrap Stack
