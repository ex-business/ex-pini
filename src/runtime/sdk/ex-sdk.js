// SDK 只负责注册与请求关联，宿主在每次调用前复核清单、授权与预算。
(function(native, global) {
'use strict';
const stringify = JSON.stringify, parse = JSON.parse, P = Promise,
      calls = new Map;
let serial = 0;
const api = Object.freeze({
  register : (id, handler) => native.add(id, handler),
  call : (method, params) => new P((resolve, reject) => {
    const id = String(++serial);
    calls.set(id, {resolve, reject});
    try {
      native.call(id, method, stringify(params === undefined ? {} : params))
    } catch (e) {
      calls.delete(id);
      reject(e)
    }
  })
});
Object.defineProperty(global, 'ex',
                      {value : api, writable : false, configurable : false});
return {
  invoke : (job, handler, params) => {
    let value;
    try {
      value = handler(parse(params))
    } catch (e) {
      native.finish(job, false, stringify({value : String(e)}));
      return
    }
    P.resolve(value).then(
        value => native.finish(
            job, true, stringify({value : value === undefined ? null : value})),
        e => native.finish(job, false, stringify({value : String(e)})))
  },
  deliver : (id, ok, json) => {
    const callback = calls.get(id);
    if (!callback)
      return;
    calls.delete(id);
    const body = parse(json);
    ok ? callback.resolve(body.value)
       : callback.reject(new Error(body.error || '宿主能力请求失败'))
  }
};
})(__native, this)
