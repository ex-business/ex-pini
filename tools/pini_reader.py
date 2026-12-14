"""为受信任的本机 MCP 客户端提供只读 Pini 项目与流程查询。"""
import argparse
import json
import subprocess
import sys
from pathlib import Path

# 仅从明确指定的隔离实例读取数据。调用方不能自选命令、连接文件或附加启动参数。
COMMANDS = {
    "projects.list": "列出项目 ID 与名称。",
    "teams.runtime-list": "列出需求。collection 只能为 requirements。",
    "flows.preview": "只读预览需求匹配，intent 取 -1 自动、0 默认、1 缺陷、2 审查、3 新功能。",
}


def invoke(args, method, params):
    result = subprocess.run(
        [args.pini, "--endpoint", args.endpoint, method, "--stdin"],
        input=json.dumps(params).encode(),
        capture_output=True, timeout=16, check=False,
    )
    try:
        data = json.loads(result.stdout)
    except ValueError as exc:
        raise OSError from exc
    if not isinstance(data, dict) or (method == "capabilities" and not data.get("ok")):
        raise OSError
    return data


def tools(args):
    catalog = invoke(args, "capabilities", {})["result"]["schemas"]
    available = {}
    for method, description in COMMANDS.items():
        entry = catalog.get(method, {})
        if not entry.get("typed"):
            continue
        schema = entry["inputSchema"]
        if method == "teams.runtime-list":
            schema["properties"]["collection"]["enum"] = ["requirements"]
        name = method.replace(".", "_").replace("-", "_")
        available[name] = (method, dict(name=name, description=description,
                                        inputSchema=schema,
                                        annotations={"readOnlyHint": True}))
    return available


def dispatch(args, request):
    method = request["method"]
    params = request.get("params", {})
    if not isinstance(params, dict) or not isinstance(method, str):
        raise ValueError
    if method == "initialize":
        return {"protocolVersion": params["protocolVersion"],
                "capabilities": {"tools": {}},
                "serverInfo": {"name": "pini-reader", "version": "1.0.0"}}
    if method == "ping":
        return {}
    if method == "tools/list":
        return {"tools": [item for _, item in tools(args).values()]}
    if method != "tools/call":
        return None
    command, _ = tools(args)[params["name"]]
    values = params.get("arguments", {})
    if not isinstance(values, dict):
        raise ValueError
    if command == "teams.runtime-list" and values.get("collection") != "requirements":
        raise ValueError
    data = invoke(args, command, values)
    # 返回业务阻塞原因即可，运行凭据、提示正文和流程图不交给外部调用者。
    if command == "flows.preview" and data.get("ok"):
        data["result"] = {k: v for k, v in data["result"].items()
                          if k in ("name", "version", "ready", "issues", "error")}
    elif command in ("projects.list", "teams.runtime-list") and data.get("ok"):
        for item in data["result"]["items"]:
            if command == "teams.runtime-list":
                item["title"] = (item.get("versions") or [{}])[-1].get("name")
            for key in list(item):
                if key not in ("id", "title", "project"):
                    del item[key]
    return {"content": [{"type": "text", "text": json.dumps(data, ensure_ascii=False)}],
            "isError": not data.get("ok")}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--pini", required=True, type=Path)
    parser.add_argument("--endpoint", required=True, type=Path)
    args = parser.parse_args()
    if not args.pini.is_absolute() or not args.endpoint.is_absolute():
        parser.error("必须显式指定 CLI 与连接文件的绝对路径")
    for line in sys.stdin:
        response = {"jsonrpc": "2.0", "id": None}
        try:
            request = json.loads(line)
            if not isinstance(request, dict) or "id" not in request:
                continue
            if type(request["id"]) not in (str, int):
                raise ValueError
            response["id"] = request["id"]
            result = dispatch(args, request)
            if result is None:
                response["error"] = {"code": -32601, "message": "不支持的方法"}
            else:
                response["result"] = result
        except (ValueError, KeyError, IndexError, TypeError, RecursionError):
            response["error"] = {"code": -32602, "message": "只读命令、参数或实例响应无效"}
        except (OSError, subprocess.SubprocessError):
            response["error"] = {"code": -32001, "message": "无法调用指定的 Pini 实例"}
        print(json.dumps(response), flush=True)


if __name__ == "__main__":
    main()
