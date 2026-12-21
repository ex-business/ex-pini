# 执行核心可独立构建，不要求存在桌面工具链、日历引擎或 WebEngine。
add_library(pini_workflow_engine STATIC runtime/workflow/engine.cpp
    runtime/workflow/graph_execution.cpp runtime/workflow/plan_contract.cpp runtime/workflow/replan_contract.cpp)
target_link_libraries(pini_workflow_engine PUBLIC ex_agent_domain)
target_compile_options(pini_workflow_engine PRIVATE -Wall -Wextra -Wpedantic)
add_executable(pini-runtime runtime/core_main.cpp)
target_link_libraries(pini-runtime PRIVATE ex_agent_worker pini_workflow_engine)
set_target_properties(pini-runtime PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/runtime")
install(TARGETS pini-runtime RUNTIME DESTINATION bin COMPONENT PiniRuntime EXCLUDE_FROM_ALL)
if(PINI_CORE_ONLY)
    add_executable(pini plugins/workbench_control/pini.cpp)
    target_link_libraries(pini PRIVATE ex_agent_ipc)
    install(TARGETS pini RUNTIME DESTINATION bin COMPONENT PiniRuntime EXCLUDE_FROM_ALL)
endif()
