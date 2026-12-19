# 运行契约与注册表独立于各引擎；增加适配器不需要让Codex依赖其实现。
qt_add_library(ex_agent_runtime_contract STATIC runtime_run.h)
target_link_libraries(ex_agent_runtime_contract PUBLIC ex_agent_domain Qt6::Core)
# 记忆策略独立于 UI、模型和存储，由宿主传入已核验的授权范围。
add_library(pini_memory_engine STATIC memory/engine.cpp memory/engine.h)
target_link_libraries(pini_memory_engine PUBLIC Qt6::Core)
target_compile_options(pini_memory_engine PRIVATE -Wall -Wextra -Wpedantic)
# 上下文只依赖数据类型和 Core，不拉入图像解码、桌面或任何具体模型实现。
add_library(pini_context_engine STATIC context/engine.cpp context/engine.h
    ../application/agent/history_context.cpp ../application/agent/history_context.h
    ../infrastructure/storage/conversation_image_path.cpp)
target_link_libraries(pini_context_engine PUBLIC ex_agent_domain)
target_compile_options(pini_context_engine PRIVATE -Wall -Wextra -Wpedantic)
qt_add_library(ex_agent_openai STATIC openai/credentials.cpp openai/credentials.h
    openai/shell_tool.cpp openai/shell_tool.h openai/image_input.cpp openai/image_input.h openai/file_tools.cpp openai/file_tools.h openai/responses_run.cpp openai/responses_run.h)
target_link_libraries(ex_agent_openai PUBLIC ex_agent_runtime_contract Qt6::Network Qt6::Gui)
target_compile_options(ex_agent_openai PRIVATE -Wall -Wextra -Wpedantic)
qt_add_library(ex_agent_model_gateway STATIC
    ../plugins/model_gateway/connection.cpp ../plugins/model_gateway/connection.h
    ../plugins/model_gateway/chat_run.cpp ../plugins/model_gateway/chat_run.h)
target_link_libraries(ex_agent_model_gateway PUBLIC ex_agent_openai Qt6::Network PRIVATE pini_context_engine)
target_compile_options(ex_agent_model_gateway PRIVATE -Wall -Wextra -Wpedantic)
qt_add_library(ex_agent_codex STATIC
    ../plugins/diff_review/patch_lines.cpp ../plugins/diff_review/codex_evidence.cpp
    codex/thread_input.cpp codex/thread_input.h
    ../plugins/agent_activity/activity_store.cpp
    codex/codex_account.cpp codex/codex_account.h
    codex/codex_connection.cpp codex/codex_connection.h
    codex/model_catalog.cpp codex/model_catalog.h
    codex/codex_run.cpp codex/codex_run.h)
target_link_libraries(ex_agent_codex PUBLIC ex_agent_runtime_contract)
target_compile_options(ex_agent_codex PRIVATE -Wall -Wextra -Wpedantic)
qt_add_library(ex_agent_cli STATIC cli/pi_guard_install.cpp cli/process_scope.cpp cli/process_scope.h cli/cli_run.cpp cli/cli_run.h cli/session_binding.cpp cli/session_binding.h cli/pi_run.cpp cli/claude_run.cpp)
qt_add_resources(ex_agent_cli native_cli_guard PREFIX "/native-cli" BASE cli FILES cli/pi_guard.mjs)
target_link_libraries(ex_agent_cli PUBLIC ex_agent_runtime_contract ex_agent_codex)
target_compile_options(ex_agent_cli PRIVATE -Wall -Wextra -Wpedantic)
qt_add_library(ex_agent_acp STATIC ../plugins/acp_agent/connection.cpp ../plugins/acp_agent/connection.h
    ../plugins/acp_agent/acp_run.cpp ../plugins/acp_agent/acp_run.h)
target_link_libraries(ex_agent_acp PUBLIC ex_agent_runtime_contract ex_agent_cli)
target_compile_options(ex_agent_acp PRIVATE -Wall -Wextra -Wpedantic)
# 第三方兼容 API 只是网关中的一个适配器，宿主和工作进程共用请求契约。
add_library(pini_model_gateway STATIC models/gateway.cpp models/gateway.h models/request.cpp models/request.h)
target_link_libraries(pini_model_gateway PUBLIC ex_agent_runtime_contract pini_context_engine
    PRIVATE ex_agent_codex ex_agent_openai ex_agent_cli ex_agent_model_gateway ex_agent_acp)
target_compile_options(pini_model_gateway PRIVATE -Wall -Wextra -Wpedantic)
qt_add_library(ex_agent_runtime STATIC runtime_worker.cpp runtime_worker.h)
target_link_libraries(ex_agent_runtime PUBLIC pini_model_gateway)
target_compile_options(ex_agent_runtime PRIVATE -Wall -Wextra -Wpedantic)
