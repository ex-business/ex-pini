"""构建时转换随包的 Pini GLB，运行时不解析用户输入或执行 Python。"""
import json
import struct
import sys
from pathlib import Path

source, output = map(Path, sys.argv[1:])
raw = source.read_bytes()
size = struct.unpack_from('<I', raw, 12)[0]
model = json.loads(raw[20:20+size])
data = memoryview(raw)[28+size:]
skin, = model['skins']
joints = skin['joints']
nodes = model['nodes']
clip, = model['animations']
frames = [1, 12, 25, 44, 61, 78, 99, 116]


def rows(view, offset, code, count):
    info = model['bufferViews'][view]
    start = info.get('byteOffset', 0) + offset
    fmt = struct.Struct('<' + code)
    stride = info.get('byteStride', fmt.size)
    return [fmt.unpack_from(data, start + n * stride) for n in range(count)]


def read(index):
    item = model['accessors'][index]
    count = item['count']
    width = {'SCALAR': 1, 'VEC3': 3, 'VEC4': 4, 'MAT4': 16}[item['type']]
    code = {5121: 'B', 5123: 'H', 5125: 'I', 5126: 'f'}[item['componentType']] * width
    result = [(0,) * width] * count
    if 'bufferView' in item:
        result = rows(item['bufferView'], item.get('byteOffset', 0), code, count)
    # Blender 会省略不变顶点，稀疏增量必须按原索引还原。
    if 'sparse' in item:
        sparse = item['sparse']
        ix, val = sparse['indices'], sparse['values']
        kind = {5121: 'B', 5123: 'H', 5125: 'I'}[ix['componentType']]
        keys = rows(ix['bufferView'], ix.get('byteOffset', 0), kind, sparse['count'])
        values = rows(val['bufferView'], val.get('byteOffset', 0), code, sparse['count'])
        for (key,), value in zip(keys, values):
            result[key] = value
    return result


tracks = {}
for channel in clip['channels']:
    target = channel['target']
    track = clip['samplers'][channel['sampler']]
    ts = read(track['input'])
    values = read(track['output'])
    step = 7 if target['path'] == 'weights' else 1
    if len(ts) * step != len(values):
        raise ValueError('表情轨道长度不匹配')
    samples = []
    for frame in frames:
        i = min(range(len(ts)), key=lambda k: abs(ts[k][0]*24-frame))
        samples.append(values[i] if step == 1 else tuple(v[0] for v in values[i*7:i*7+7]))
    tracks[target['node'], target['path']] = samples

parents = {child: p for p in joints for child in nodes[p].get('children', [])}
inverse = read(skin['inverseBindMatrices'])
names = [nodes[n]['name'] for n in joints]
if len(joints) != 23 or len(inverse) != len(joints):
    raise ValueError('模型骨架版本不匹配')
header = ['#pragma once', 'namespace model {']
def array(name, values):
    header.append('inline constexpr float ' + name + '[] = {' +
                  ','.join(str(float(x))+'f' for row in values for x in row) + '};')
for i, n in enumerate(joints):
    parent = joints.index(parents[n]) if n in parents else -1
    if parent >= i or any(abs(x-1) > .0001 for s in tracks[n,'scale'] for x in s):
        raise ValueError('只支持父节点在前、单位缩放的骨架')
    header.append('inline constexpr int '+names[i].replace('-', 'Minus')+' = '+str(i)+';')
header.append('inline constexpr int parent[] = {' + ','.join(
    str(joints.index(parents[n])) if n in parents else '-1' for n in joints) + '};')
array('inverse', inverse)
for path in ['translation', 'rotation']:
    array(path, [tracks[n,path][k] for k in range(8) for n in joints])

vertices, morphs, indices = bytearray(), bytearray(), []
palette = ['耳心','奶白','嘴型','午夜面罩','暖白灯','蓝莓软胶','红晕','靛蓝包边']
for ni, node in enumerate(nodes):
    if 'mesh' not in node:
        continue
    for prim in model['meshes'][node['mesh']]['primitives']:
        attrs = prim['attributes']
        pos, normal, bones, weights = [read(attrs[k]) for k in
                                      ('POSITION','NORMAL','JOINTS_0','WEIGHTS_0')]
        material = palette.index(model['materials'][prim['material']]['name'])
        base = len(vertices)//48
        for (index,) in read(prim['indices']):
            if index >= len(pos):
                raise ValueError('顶点索引越界')
            indices.append(base+index)
        targets = [read(t['POSITION']) for t in prim.get('targets', [])]
        # 沿用原顶点步长，区分眼睑和眉毛，眨眼只影响眼睑。
        feature = 1 if node['name'].startswith('眼睛') else (
            2 if node['name'].startswith('眉毛') else 0)
        for i, v in enumerate(pos):
            offset = len(morphs)//12 if targets else -1
            if targets:
                for sample in tracks[ni, 'weights']:
                    morphs.extend(struct.pack('<3f', *(sum(w*a[i][k] for w,a in
                        zip(sample,targets)) for k in range(3))))
            if max(bones[i]) >= len(joints):
                raise ValueError('蒙皮索引越界')
            vertices.extend(struct.pack('<6f4B4eIiI', *v, *normal[i], *bones[i],
                                        *weights[i], material, offset,
                                        feature))
index_data = struct.pack('<%dI' % len(indices), *indices)
for name, block in [('vertices',vertices),('morphs',morphs),('indices',index_data)]:
    header.append(f'inline constexpr int {name}Bytes = {len(block)};')
header.append('}')
(output/'model.h').write_text('\n'.join(header)+'\n')
(output/'Pini.mesh').write_bytes(vertices+morphs+index_data)
