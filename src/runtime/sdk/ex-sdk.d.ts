// 接口由插件宿主注入。注册清单外的命令、未授权能力和超出预算的请求会被拒绝。
type PiniValue = null | string | boolean | number | PiniValue[] | PiniObject;
interface PiniObject { [key: string]: PiniValue }
interface PiniPluginSDK {
    register(id: string, handler: (params: PiniObject) =>
        PiniValue | void | Promise<PiniValue | void>): void;
    call(method: string, params?: PiniObject): Promise<PiniValue>;
}
declare const ex: Readonly<PiniPluginSDK>;
