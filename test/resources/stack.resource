*** Settings ***
Documentation     Shared Compose invocation for the test suites. Always passes
...               explicit -f files, an empty --env-file (no project .env), and
...               an isolated project name.
Library           Process

*** Variables ***
${TEST_DIR}         ${CURDIR}${/}..
${ROOT}             ${TEST_DIR}${/}..
${EMPTY_ENV_FILE}   ${TEST_DIR}${/}fixtures${/}empty.env

*** Keywords ***
Run Compose
    [Arguments]    ${project}    ${overlay}    @{arguments}
    ${result}=    Run Process    docker    compose
    ...    --project-directory    ${ROOT}
    ...    --env-file    ${EMPTY_ENV_FILE}
    ...    -f    ${ROOT}${/}compose.yml
    ...    -f    ${overlay}
    ...    -p    ${project}
    ...    @{arguments}
    RETURN    ${result}

Run Compose Base
    [Arguments]    ${project}    @{arguments}
    ${result}=    Run Process    docker    compose
    ...    --project-directory    ${ROOT}
    ...    --env-file    ${EMPTY_ENV_FILE}
    ...    -f    ${ROOT}${/}compose.yml
    ...    -p    ${project}
    ...    @{arguments}
    RETURN    ${result}

Check Process Succeeded
    [Arguments]    ${result}
    Should Be Equal As Integers    ${result.rc}    0
    ...    msg=stdout: ${result.stdout}\nstderr: ${result.stderr}

Dump Database
    [Documentation]    Writes a custom-format pg_dump of the running stack to
    ...    the given path. Redirects in bash so the binary never passes through
    ...    Robot's text capture.
    [Arguments]    ${project}    ${overlay}    ${output}
    ${command}=    Catenate    SEPARATOR=${SPACE}
    ...    docker compose --project-directory ${ROOT} --env-file ${EMPTY_ENV_FILE}
    ...    -f ${ROOT}${/}compose.yml -f ${overlay} -p ${project}
    ...    exec -T postgres pg_dump -U netbox -Fc netbox > ${output}
    ${result}=    Run Process    bash    -c    ${command}
    Check Process Succeeded    ${result}

Seed Database
    [Documentation]    Restores the bootstrap fixture into the running
    ...    database service, before the application starts.
    [Arguments]    ${project}    ${overlay}    ${dump}
    ${command}=    Catenate    SEPARATOR=${SPACE}
    ...    docker compose --project-directory ${ROOT} --env-file ${EMPTY_ENV_FILE}
    ...    -f ${ROOT}${/}compose.yml -f ${overlay} -p ${project}
    ...    exec -T postgres pg_restore -U netbox -d netbox --no-owner --no-privileges --exit-on-error
    ...    < ${dump}
    ${result}=    Run Process    bash    -c    ${command}
    Check Process Succeeded    ${result}

Dump Logs
    [Documentation]    Prints the stack's container logs to the console and the
    ...    Robot report. Called from suite teardown, before containers are
    ...    removed, so a failed run carries its evidence.
    [Arguments]    ${project}    ${overlay}    ${tail}=200
    ${result}=    Run Compose    ${project}    ${overlay}    logs    --no-color    --tail=${tail}
    Log To Console    \n----- compose logs: ${project} (tail ${tail} per service) -----
    Log To Console    ${result.stdout}
    Log    ${result.stdout}
