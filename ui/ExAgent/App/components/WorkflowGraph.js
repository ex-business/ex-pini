.pragma library

// 图编辑契约使用数字类型；发布快照不能随草稿编辑改变。
var Employee = 1, Condition = 2, Parallel = 3, Loop = 4, Approval = 5, End = 6
function initial() {
    return {version:1,nodes:[{id:"analysis",name:"需求分析",kind:1,x:280,y:40,employee:"",limit:3},{id:"review",name:"需求评审",kind:5,x:280,y:180,employee:"",limit:3},{id:"end",name:"交付",kind:6,x:280,y:320,employee:"",limit:3}],edges:[{from:"analysis",to:"review",label:""},{from:"review",to:"end",label:""}]}
}
function copy(value) { return JSON.parse(JSON.stringify(value)) }
function validate(graph, translate) {
    var t=translate || function(value){return value}
    var errors=[], ids=new Set(), nodes=graph.nodes || [], edges=graph.edges || []
    if(!nodes.length)errors.push(t("流程至少需要一个节点"))
    nodes.forEach(function(n){
        if(!n.id || ids.has(n.id))errors.push(t("节点标识重复或为空"))
        ids.add(n.id)
        if(!n.name.trim())errors.push(t("节点名称不能为空"))
        if(n.kind===Employee && !n.employee)errors.push(n.name+t("：未分配数字员工"))
        if(n.kind===Loop && (!Number.isInteger(n.limit)||n.limit<1||n.limit>100))errors.push(n.name+t("：循环上限须为1至100"))
        var exits=edges.filter(function(e){return e.from===n.id})
        if(n.kind!==End && !exits.length)errors.push(n.name+t("：缺少输出连接"))
        if(n.kind===Condition && !exits.some(function(e){return e.label==="default"}))errors.push(n.name+t("：缺少默认分支"))
        if(n.kind===Parallel && exits.length<2)errors.push(n.name+t("：并行至少需要两路"))
    })
    edges.forEach(function(e){if(!ids.has(e.from)||!ids.has(e.to)||e.from===e.to)errors.push(t("连接目标无效"))})
    var starts=nodes.filter(function(n){return !edges.some(function(e){return e.to===n.id})})
    if(starts.length!==1)errors.push(t("流程必须有且只有一个入口"))
    if(!nodes.some(function(n){return n.kind===End}))errors.push(t("流程缺少结束节点"))
    function reachable(id, seen) {
        if(seen.has(id))return
        seen.add(id)
        edges.filter(function(e){return e.from===id}).forEach(function(e){reachable(e.to,seen)})
    }
    if(starts.length===1){var reached=new Set();reachable(starts[0].id,reached);if(nodes.some(function(n){return !reached.has(n.id)}))errors.push(t("存在入口不可达的节点"))}
    nodes.filter(function(n){return n.kind===Parallel}).forEach(function(n){
        var branches=edges.filter(function(e){return e.from===n.id}).map(function(e){var found=new Set();reachable(e.to,found);return found})
        if(branches.length>1 && !nodes.some(function(target){return target.id!==n.id&&branches.every(function(branch){return branch.has(target.id)})}))errors.push(n.name+t("：并行分支缺少共同汇合节点"))
    })
    // 循环必须经过显式循环节点，禁止普通节点形成隐式死循环。
    var visiting=new Set(),visited=new Set()
    function visit(id){
        if(visiting.has(id)){errors.push(t("存在未声明的循环连接"));return}
        if(visited.has(id))return
        var n=nodes.find(function(n){return n.id===id})
        if(!n || n.kind===Loop)return
        visiting.add(id)
        edges.filter(function(e){return e.from===id}).forEach(function(e){visit(e.to)})
        visiting.delete(id);visited.add(id)
    }
    nodes.forEach(function(n){visit(n.id)})
    return Array.from(new Set(errors))
}
