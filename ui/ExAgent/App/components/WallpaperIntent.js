.pragma library

// 模型仅能建议视觉参数，不接受路径、URL、脚本、账号或项目设置。
const limits = {mode:[0,2],effect:[0,2],strength:[0,100],blur:[0,100],
                density:[8,128],speed:[25,250],size:[2,12],motion:[0,1],fade:[0,1],interact:[0,1]}
const names = {mode:"底图",effect:"叠加效果",strength:"背景强度",blur:"磨砂强度",
               density:"粒子密度",speed:"速度",size:"大小",motion:"播放动画",fade:"透明度渐变",interact:"随机互动"}
function valid(plan) {
    if (!plan || ![0,1].includes(plan.scope) || Object.keys(plan).length !== 2
        || !plan.patch || typeof plan.patch !== "object" || Array.isArray(plan.patch)) return false
    const keys = Object.keys(plan.patch)
    return keys.length > 0 && keys.every(k => {
        const n = plan.patch[k]
        return Object.prototype.hasOwnProperty.call(limits,k) && Number.isInteger(n)
            && n >= limits[k][0] && n <= limits[k][1]
    })
}
function extract(text) {
    if (text.length > 32768 || text.split("```pini-appearance").length !== 2
        || /```pini-(config|trigger)/.test(text)) return null
    const match = text.match(/(?:^|\n)```pini-appearance[ \t]*\r?\n([\s\S]{1,1024}?)\r?\n```[ \t]*(?:\r?\n|$)/)
    if (!match) return null
    try {
        const plan = JSON.parse(match[1])
        return valid(plan) ? plan : null
    } catch (_) { return null }
}
function local(text) {
    const p = {}
    if (/首页/.test(text) && /聊天|会话/.test(text)) return null
    if (/关闭背景/.test(text)) { p.mode=1; p.effect=0 }
    else if (/跟随主题/.test(text)) p.mode=0
    else if (/无背景|关闭底图|关闭极光|关闭背景/.test(text)) p.mode=1
    else if (/极光/.test(text)) p.mode=2
    if (/(?:关闭|取消|停止|不要|无)(?:下雪|雪花|轻雪|微光粒子|微光|粒子|特效|飘雪|降雪|雪)/.test(text)) p.effect=0
    else if (/雪/.test(text)) p.effect=1
    else if (/微光|粒子(?!密度|大小|速度)/.test(text)) p.effect=2
    if (/暂停|关闭动画/.test(text)) p.motion=0
    else if (/播放|开启动画|恢复动画/.test(text)) p.motion=1
    if (/互动|交互/.test(text)) p.interact=/关闭(随机)?(互动|交互)/.test(text)?0:1
    if (/渐变|呼吸/.test(text)) p.fade=/关闭(透明度)?(渐变|呼吸)/.test(text)?0:1
    for (const [k,label] of Object.entries({density:"密度",speed:"速度",size:"大小",strength:"强度",blur:"磨砂"})) {
        const m=text.match(new RegExp((k==="strength" ? "(?:^|[^砂])" : "")+label+(k==="blur"?"(?:强度)?":"")+"[ ：:为到]*(-?[0-9.]+)"))
        if (m) p[k]=Number(m[1])
    }
    const alpha=text.match(/透明度[ ：:为到]*(-?[0-9.]+)/)
    if (alpha) p.strength=100-Number(alpha[1])
    const plan={scope:/首页/.test(text)?0:1,patch:p}
    return valid(plan)?plan:null
}
function value(key,n,tr) {
    if(key==="mode")return tr(["跟随主题","无背景","极光松林","自定义背景"][n])
    if(key==="effect")return tr(["无","轻雪","微光粒子"][n])
    if(key==="fade"||key==="motion"||key==="interact")return tr(n?"已开启":"已关闭")
    return String(n)+(key==="size"?" px":key==="density"?"":"%")
}
