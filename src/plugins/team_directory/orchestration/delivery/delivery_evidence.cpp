#include "delivery_evidence.h"
#include "runtime/workflow/web_delivery_limits.h"
#include "plugins/team_directory/orchestration/requirements/requirement_flow.h"
#include "plugins/team_directory/runtime_helpers.h"
#include <QJsonDocument>
#include <QCryptographicHash>
#include <QDir>
#include <QFile>
#include <QtEndian>
#include <QRegularExpression>
#ifdef Q_OS_UNIX
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>
#endif

namespace exagent::teams::orchestration {
bool needsEvidence(const QJsonObject &root, const QJsonObject &task) {
    const auto key = task["plan"].toObject().value("key").toString();
    if (key != "validation" && key != "acceptance") return false;
    // 仅约束需求流程新派发的验收步骤，不能误伤用户自定义的同名节点。
    for (const auto &v : root["requirementFlows"].toArray()) {
        const auto flow = v.toObject();
        if (flow.contains("acceptance") && requirementFlowWorkflows(flow).contains(task["workflow"])) return true;
    }
    return false;
}
namespace {
constexpr int maxFiles = 12;
// 本次验证只接受同批开发明确申报的一项主成果。旧报告没有专用标记时，仍须在原报告中找到文件名。
QString outputPath(const QString &text) {
    const auto last = text.lastIndexOf("PINI_OUTPUT=");
    return last < 0 ? QString{} : text.mid(last + 12).section('\n', 0, 0).trimmed();
}
bool validPath(const QString &path) {
    if (path.isEmpty() || path.size() > 512 || QDir::isAbsolutePath(path) ||
        path.contains('\\') || path.contains(':') || path.contains(QChar::Null)) return false;
    for (const auto &part : path.split('/'))
        if (part.isEmpty() || part.startsWith('.')) return false;
    // 交付证据只接收可核对的实现和设计文件，排除计划、日志、凭据和临时产物。
    static const QSet<QString> formats{"html","htm","js","mjs","jsx","tsx","ts","vue","svelte","css","scss",
        "c","cc","cpp","h","hpp","qml","rs","py","go","java","kt","swift","cs","rb","php","sql","sh",
        "dart","scala","lua","zig","ex","exs","r","m","mm","svg","png","webp","jpg","jpeg","fig","pdf"};
    return formats.contains(QFileInfo(path).suffix().toLower());
}
struct Manifest {
    QSet<QString> paths;
    // 旧交付尚无结构化清单，按工作流逐项匹配原开发报告，不允许拿另一任务的材料顶替。
    QHash<QString, QString> legacy;
};
Manifest deliverables(const QJsonObject &root, const QJsonObject &task) {
    Manifest result;
    QSet<QString> workflows;
    if (task["plan"].toObject()["key"] == "validation") {
        workflows.insert(task["workflow"].toString());
    } else {
        for (const auto &v : root["requirementFlows"].toArray()) {
            const auto flow = v.toObject();
            const auto rounds = flow["acceptance"].toArray();
            if (rounds.isEmpty() || rounds.last().toObject()["workflow"] != task["workflow"]) continue;
            for (const auto &job : flow["jobs"].toArray())
                workflows.insert(job.toObject()["attempts"].toArray().last().toString());
        }
    }
    for (const auto &v : root["tasks"].toArray()) {
        const auto dev = v.toObject();
        const auto workflow = dev["workflow"].toString();
        if (!workflows.contains(workflow) || dev["plan"].toObject()["key"] != "development" ||
            dev["state"] != 4 || dev["project"] != task["project"] || dev["workspace"] != task["workspace"]) continue;
        const auto text = dev["result"].toString();
        const auto path = outputPath(text);
        if (path.isEmpty()) result.legacy.insert(workflow, text);
        else result.paths.insert(path);
        workflows.remove(workflow);
    }
    if (!workflows.isEmpty()) result.paths.insert(QString{});
    return result;
}
}
QString evidenceInstructions(const QJsonObject &root, const QJsonObject &task) {
    const auto manifest = deliverables(root, task);
    auto paths = manifest.paths;
    for (auto it = manifest.legacy.cbegin(); it != manifest.legacy.cend(); ++it)
        paths.insert(QStringLiteral("旧任务 %1 须核对其开发报告中的实际交付路径").arg(it.key()));
    return QStringLiteral(
        "\n\n本次测试或整体验收以此为最终回执格式：只输出一个 JSON 对象，version=1，summary 最多4096字。"
        "对照本阶段实际交付范围独立核查。decision=1 时必须额外提供 evidence 数组（单任务1项，整体验收最多12项），"
        "每项严格为 {\"path\":\"工作区内实际交付文件相对路径\",\"sha256\":\"该文件当前字节的小写SHA256；受限无Shell时填host由宿主核算\","
        "\"check\":\"已执行的验证动作或已复核的证据来源\",\"observed\":\"具体观测值和范围\"}。"
        "单文件最多4MiB，合计最多8MiB，不得引用密钥或临时文件。优先选择实际实现，不能只引用计划。"
        "已有证据只在版本、文件及覆盖范围相符时复用，说明来源，不把计划当作实测。"
        "证据不足且未发现业务缺陷时只返回 version、decision=3、summary（具体缺口）、need（数字1文件复核、2浏览器、3额外执行权限）。"
        "整体验收确认单项缺陷时在 replan 中增加 target，填写本轮对应开发实现任务的来源 ID。"
        "decision=2 时不带 evidence，必须提供 replan 对象，包含 cause（512字）、action（1024字）、"
        "verify（512字），写清原因、局部修正方案和可复用及需重新检查的证据。禁止扩大权限或自动批准。"
        "仅列本轮开发实际申报的主成果，整体验收必须复核各项交付，文件不一致时以当前内容重新验证。"
        "每个动作和结果至少4个字符，严禁仅提供计划。需覆盖的路径：") + QStringList(paths.values()).join("、");
}
bool validEvidence(const QJsonValue &records) {
    const auto entries = records.toArray();
    if (entries.isEmpty() || entries.size() > maxFiles) return false;
    static const QRegularExpression hash(QStringLiteral("\\A[a-f0-9]{64}\\z"));
    QSet<QString> paths;
    for (const auto &item : entries) {
        const auto row = item.toObject();
        const auto path = row["path"].toString();
        if (!validPath(path) || row.size() != 4 || paths.contains(path) || !hash.match(row["sha256"].toString()).hasMatch() ||
            path.isEmpty() || path.size() > 512 || QDir::isAbsolutePath(path) || path.contains('\\') ||
            path.contains(':') || path.contains(QChar::Null)) return false;
        for (const auto &part : path.split('/'))
            if (part.isEmpty() || part.startsWith('.')) return false;
        paths.insert(path);
        for (const auto &key : {"check", "observed"}) {
            const auto text = row[key].toString().trimmed();
            if (text.size() < 4 || text == "尚未执行" || text == "未做验证" || text.size() > 1024 || text.contains(QChar::Null)) return false;
        }
    }
    return true;
}
namespace {
// 只读取授权目录中的普通文件。逐段拒绝符号链接，不允许模型指定外部路径或阻塞设备。
bool matches(const QString &dir, const QString &path, QString &hash, qint64 &remaining, QString *excerpt = nullptr, QByteArray *bytes = nullptr) {
    QFile file;
#ifdef Q_OS_UNIX
    int fd = ::open(QFile::encodeName(dir).constData(), O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    const auto parts = path.split('/');
    for (int i = 0; fd >= 0 && i < parts.size(); ++i) {
        const int flags = O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK |
                          (i + 1 < parts.size() ? O_DIRECTORY : 0);
        const int child = ::openat(fd, QFile::encodeName(parts[i]).constData(), flags);
        ::close(fd);
        fd = child;
    }
    if (fd < 0) return false;
    struct stat meta{};
    if (::fstat(fd, &meta) != 0 || !S_ISREG(meta.st_mode) || meta.st_nlink != 1 ||
        !file.open(fd, QIODevice::ReadOnly, QFileDevice::AutoCloseHandle)) {
        ::close(fd);
        return false;
    }
#else
    const QFileInfo info(QDir(dir).filePath(path));
    if (!info.isFile() || info.canonicalFilePath() != info.absoluteFilePath()) return false;
    file.setFileName(info.absoluteFilePath());
    if (!file.open(QIODevice::ReadOnly)) return false;
#endif
    const auto size = file.size();
    if (size <= 0 || size > remaining || size > 4 * 1024 * 1024) return false;
    remaining -= size;
    const auto data = file.read(size + 1);
    if (data.size() != size) return false;
    const auto digest = QString::fromLatin1(QCryptographicHash::hash(data, QCryptographicHash::Sha256).toHex());
    if (hash == "host") hash = digest;
    if (bytes) *bytes = data;
    // 并行验收使用独立工作树。附带与摘要同一次读取的有限文本，绝不把二进制当正文。
    if (excerpt && (path.endsWith(".txt") || path.endsWith(".md") || path.endsWith(".json"))) {
        const auto text = QString::fromUtf8(data.left(2048));
        if (!text.contains(QChar::Null)) *excerpt = text.simplified().left(480);
    }
    return digest == hash;
}
}
// 补充证据与交付清单分开，证据变化不改变原版文件摘要。沿用无链接、普通文件读取限制。
bool validSupplementPath(const QString &path) {
    static const QRegularExpression allowed(QStringLiteral(
        R"(\A(?:[a-zA-Z0-9_-]+/)*evidence/[a-zA-Z0-9_-]+\.(?:txt|md|json|png|jpg|pdf)\z)"));
    return path.size() <= 200 && allowed.match(path).hasMatch();
}
// 硬失败重试使用独立文件名，保留首轮现场。只接受宿主派生的本组原名或唯一重试名。
static QString capturePrefix(const QString &base,int group,const QJsonObject &proof) {
    const auto prefix=base+"-"+QString::number(group);
    return proof["record"]==prefix+"-r1.json" ? prefix+"-r1" : prefix;
}
// 仅投影取证时已落账的步骤，不改变验收判定。组号、步号从 1 开始，双零只列定位信息。
QVariantMap planImages(const QString &directory, const QJsonObject &proof, const QJsonObject &plan,
                       const QJsonObject &developer, int group, int step) {
    const auto id = plan["id"].toString();
    const auto folder = QStringLiteral("delivery-") + plan["workflow"].toString();
    const auto entry = folder + "/index.html";
    const auto assets = developer["deliveryFiles"].toObject();
    const auto path = proof["record"].toString();
    const bool grouped = path.endsWith("-index.json");
    const auto base = path.chopped(grouped ? 11 : 5);
    const bool listing = group == 0 && step == 0;
    if (!assets.contains(entry) || !validSupplementPath(path) || !path.endsWith(".json") ||
        !base.startsWith(folder + "/evidence/" + id + "-") ||
        (!listing && (group < 1 || group > 6 || step < 1 || step > browserActionLimit))) return {};

    // 摘要必须来自宿主索引，不接受自动采集时的 host 占位符或其他目录。
    const auto readRecord = [&](const QJsonObject &ref, const QString &file) {
        QByteArray bytes;
        auto hash = ref["recordHash"].toString();
        qint64 limit = browserRecordBytes;
        if (hash.size() != 64 || ref["record"] != file || !validSupplementPath(file) ||
            !matches(directory, file, hash, limit, nullptr, &bytes)) return QJsonObject{};
        return QJsonDocument::fromJson(bytes).object();
    };
    const auto source = QJsonDocument::fromJson(plan["result"].toString().toUtf8()).object();
    const auto scenes = grouped ? source["groups"].toArray() : QJsonArray{source};
    if (scenes.isEmpty() || scenes.size() > 6) return {};
    QJsonArray rows;
    if (grouped) {
        const auto index = readRecord(proof, path);
        rows = index["groups"].toArray();
        if (index["format"] != 2 || index["task"] != id || index["base"] != base ||
            index["developer"] != developer["id"] || index["entry"] != entry ||
            index["assets"] != assets || rows.size() != scenes.size()) return {};
    }
    QVariantMap links;
    for (int n = 0; n < scenes.size(); ++n) {
        if (!listing && n + 1 != group) continue;
        const auto scene = scenes[n].toObject();
        const auto actions = scene["actions"].toArray();
        const auto row = rows.at(n).toObject();
        if (actions.isEmpty() || actions.size() > browserActionLimit || (grouped &&
            (row["codes"] != scene["codes"] || row["expected"] != scene["expected"] ||
             row["resume"] != scene["resume"] || row["actions"] != actions))) continue;
        const auto prefix = grouped ? capturePrefix(base,n+1,row["proof"].toObject()) : base;
        const auto record = readRecord(grouped ? row["proof"].toObject() : proof, prefix + ".json");
        const auto steps = record["steps"].toArray(), shots = record["shots"].toArray();
        if (record["entry"] != entry || record["assets"] != assets || record["offline"] != true ||
            steps.size() < 2 || steps.size() > actions.size() + 1 || shots.size() < 2 || shots.size() > 22) continue;
        // 失败组只允许查看逐条对应的成功前缀。失败现场不冒充计划中的截图，也不改变验收结论。
        const auto last = steps.last().toObject();
        const bool stopped = last["observed"].toString().startsWith(QStringLiteral("失败 "));
        if (stopped) {
            if (record["issues"].toArray().isEmpty() ||
                last["skipped"].toInt(-1) != actions.size() + 1 - steps.size()) continue;
        } else if (steps.size() != actions.size() + 1) continue;
        const bool diagnostic = stopped && last.contains("failureShot");
        if (diagnostic && (last["failureShot"].toInt(-1) != shots.size() - 1 ||
                           shots.last().toObject()["label"] != QStringLiteral("操作失败现场"))) continue;

        // 首张是初始画面。自动对局还可能额外抓图，无法逐一吻合时不按标题或相邻序号猜图。
        QMap<int, int> positions;
        bool exact = true;
        for (int i = 0; i + 1 < steps.size(); ++i) {
            const auto actual = steps.at(i + 1).toObject()["action"].toString();
            const auto action = actions.at(i).toArray();
            if (action.isEmpty() || QJsonDocument::fromJson(actual.toUtf8()).array() != action) {
                exact = false;
                break;
            }
            if ((stopped && i + 2 == steps.size()) || action.first() != "snap") continue;
            const int ordinal = positions.size() + 1;
            const auto shot = shots.at(ordinal).toObject();
            if (shot["label"] != action.at(1).toString().left(45) ||
                shot["file"] != prefix + "-" + QString::number(ordinal) + ".png" ||
                shot["hash"].toString().size() != 64) {
                exact = false;
                break;
            }
            positions.insert(i + 1, ordinal);
        }
        if (!exact || positions.size() + 1 + int(diagnostic) != shots.size()) continue;
        if (listing) {
            for (auto i = positions.cbegin(); i != positions.cend(); ++i)
                links.insert(QString::number(n + 1) + "/" + QString::number(i.key()), i.value());
            continue;
        }
        if (!positions.contains(step)) return {};
        const auto shot = shots.at(positions.value(step)).toObject();
        const auto file = shot["file"].toString();
        auto hash = shot["hash"].toString();
        qint64 limit = 4 * 1024 * 1024;
        QByteArray bytes;
        // 只返回本次核对过的字节，避免 UI 再按路径打开已被替换的文件。
        if (!validSupplementPath(file) || !matches(directory, file, hash, limit, nullptr, &bytes) ||
            bytes.size() < 45 || !bytes.startsWith(QByteArray::fromHex("89504e470d0a1a0a0000000d49484452")) ||
            !bytes.endsWith(QByteArray::fromHex("0000000049454e44ae426082"))) return {};
        const auto width = qFromBigEndian<quint32>(bytes.constData() + 16);
        const auto height = qFromBigEndian<quint32>(bytes.constData() + 20);
        if (!width || !height || width > 4096 || height > 4096) return {};
        return {{"url", QStringLiteral("data:image/png;base64,") + QString::fromLatin1(bytes.toBase64())},
                {"width", width}, {"height", height}};
    }
    return links;
}

// 只读核对授权范围内的本地实拍和操作记录，不执行网页提供的命令或访问外部地址。
bool browserProofMatches(const QString &directory, const QJsonObject &proof, const QJsonObject &files, const QSet<QString> &entries, ProofUse use, QString *failure) {
    // 旧证明仍按原范围核对。新索引只能引用同一交付的原始记录及有界的同版前置证明。每一轮都要独立通过，旧失败证据不能抵扣。
    static const QRegularExpression grouped(QStringLiteral(R"(^delivery-[0-9a-f-]{36}/evidence/[0-9a-f-]{36}-[0-9a-f]{8}-index\.json$)"));
    if (grouped.match(proof["record"].toString()).hasMatch()) {
        auto current=proof;
        QString developer, folder;
        QSet<QString> required;
        QSet<QString> indices;
        for(int round=0;round<=deliveryPlan::webSupplementLimit;++round) {
            const auto path=current["record"].toString();
            if (!grouped.match(path).hasMatch() || indices.contains(path)) return false;
            // 先由已冻结的入口限定首轮及每个 previous 的目录，再读取索引，不能信任索引自报的入口。
            const auto scope=path.section('/',0,0);
            const auto expected=scope+"/index.html";
            if ((round && folder!=scope) || !files.contains(expected) ||
                (!entries.isEmpty() && !entries.contains(expected)) ||
                !current["screenshot"].toString().startsWith(scope+"/evidence/")) return false;
            indices.insert(path);
            auto digest=current["recordHash"].toString();
            QByteArray bytes;
            qint64 remaining=browserRecordBytes;
            if (!validSupplementPath(path) || digest.size()!=64 || !matches(directory,path,digest,remaining,nullptr,&bytes)) return false;
            const auto index=QJsonDocument::fromJson(bytes).object();
            const auto base=index["base"].toString(), entry=index["entry"].toString();
            const auto task=index["task"].toString();
            const auto scenes=index["groups"].toArray();
            const auto codes=index["required"].toArray();
            const auto dir=entry.section('/',0,0);
            if (index["format"]!=2 || path!=base+"-index.json" || QUuid(task).isNull() ||
                !base.startsWith(dir+"/evidence/"+task+"-") || entry!=dir+"/index.html" ||
                (!entries.isEmpty() && !entries.contains(entry)) || index["assets"]!=files ||
                !files.contains(entry) || scenes.isEmpty() || scenes.size()>6 || codes.isEmpty() ||
                QUuid(index["developer"].toString()).isNull()) return false;
            if (!round) { developer=index["developer"].toString(); folder=dir; }
            if (index["developer"]!=developer || folder!=dir) return false;
            QSet<QString> covered;
            int total=0;
            for(int n=0;n<scenes.size();++n) {
                const auto row=scenes.at(n).toObject();
                const auto child=row["proof"].toObject();
                const auto prefix=capturePrefix(base,n+1,child);
                const auto actions=row["actions"].toArray();
                const int estimate=row["estimateMs"].toInt();
                if (child["record"]!=prefix+".json" || child["screenshot"]!=prefix+".png" ||
                    (n==0 && (child["screenshot"]!=current["screenshot"] || child["imageHash"]!=current["imageHash"])) ||
                    row["codes"].toArray().isEmpty() || row["expected"].toString().trimmed().isEmpty() ||
                    estimate<1 || estimate>115000 || actions.isEmpty() || actions.size()>browserActionLimit) return false;
                total+=estimate;
                const bool resume=row["resume"]==1;
                if (row.contains("resume") && (!resume || !n)) return false;
                const auto previous=n?scenes.at(n-1).toObject():QJsonObject{};
                QSet<QString> here;
                for (const auto &code:row["codes"].toArray()) {
                    if(code.toString().isEmpty() || !codes.contains(code) || here.contains(code.toString()) ||
                       (covered.contains(code.toString()) && !(resume && previous["codes"].toArray().contains(code)))) return false;
                    here.insert(code.toString());
                    covered.insert(code.toString());
                }
                // 子记录名由宿主派生，不能再指向索引。失败动作可供诊断，但任何一组失败都不能签收。
                if (!browserProofMatches(directory,child,files,{entry},use==ProofUse::Capture?use:ProofUse::HostAcceptance)) {
                    if(failure) *failure=QStringLiteral("%1第 %2 组 %3 操作失败或证据不完整，请核对原始截图和轨迹。")
                        .arg(round?QStringLiteral("同版前序"):QStringLiteral("本轮")).arg(n+1)
                        .arg(QString::fromUtf8(QJsonDocument(row["codes"].toArray()).toJson(QJsonDocument::Compact)));
                    return false;
                }
                QByteArray raw;
                auto hash=child["recordHash"].toString();
                qint64 limit=browserRecordBytes;
                if (!matches(directory,prefix+".json",hash,limit,nullptr,&raw)) return false;
                // 逐段核对前一组实测记录，不能将独立浏览器的截图拼接为连续证据。
                const auto record=QJsonDocument::fromJson(raw).object();
                const auto predecessor=record.value("previousHash");
                if (resume ? predecessor!=previous["proof"].toObject()["recordHash"] : !predecessor.isUndefined()) return false;
                const auto steps=record["steps"].toArray();
                if (record["assets"]!=files || steps.size()>actions.size()+1 ||
                    (steps.size()!=actions.size()+1 && (use!=ProofUse::Capture || record["issues"].toArray().isEmpty()))) return false;
                for(int i=1;i<steps.size();++i) {
                    const auto action=steps.at(i).toObject()["action"].toString();
                    if (QJsonDocument::fromJson(action.toUtf8()).array()!=actions.at(i-1).toArray()) return false;
                }
            }
            if(total!=index["estimateMs"].toInt() || total>480000 || covered.size()!=codes.size() ||
                !covered.contains(required)) return false;
            required=covered;
            current=index["previous"].toObject();
            if(current.isEmpty()) return true;
        }
        return false;
    }
    const auto shot = proof["screenshot"].toString();
    const auto log = proof["record"].toString();
    if (directory.isEmpty() || !validSupplementPath(shot) || !validSupplementPath(log) ||
        !shot.endsWith(".png") || !log.endsWith(".json")) return false;
    auto imageHash = proof["imageHash"].toString();
    auto logHash = proof["recordHash"].toString();
    if (imageHash.size() != 64 || logHash.size() != 64) return false;
    QByteArray image, raw;
    qint64 limit = browserRecordBytes;
    if (!matches(directory,log,logHash,limit,nullptr,&raw)) return false;
    limit = 4 * 1024 * 1024;
    if (!matches(directory,shot,imageHash,limit,nullptr,&image) || image.size() < 45 ||
        !image.startsWith(QByteArray::fromHex("89504e470d0a1a0a0000000d49484452")) ||
        !image.endsWith(QByteArray::fromHex("0000000049454e44ae426082"))) return false;
    const auto record = QJsonDocument::fromJson(raw).object();
    const auto entry = record["entry"].toString();
    if (!entries.isEmpty() && !entries.contains(entry)) return false;
    if (QFileInfo(entry).fileName().toLower() != "index.html" || !files.contains(entry) ||
        record["sha256"] != files[entry] || record["imageHash"] != imageHash) return false;
    // 单页应用的入口可能不变，脚本和样式变化同样需要重新取证。
    const auto assets = record["assets"].toObject();
    for (auto it = files.begin(); it != files.end(); ++it) {
        const auto suffix = QFileInfo(it.key()).suffix().toLower();
        if ((suffix == "js" || suffix == "css" || suffix == "mjs") &&
            it.key().startsWith(entry.left(entry.lastIndexOf('/') + 1)) && assets[it.key()] != it.value())
            return false;
    }
    // 旧版通用记录不要求宿主轨迹；自有记录在终验和签收复核时都须与首次取证完全一致。
    const bool hostRecord = use == ProofUse::HostAcceptance ||
        (use == ProofUse::General && record.contains("traceFile") && record.contains("shots") &&
         log.startsWith("delivery-"));
    // 保存断点也必须验证全组截图与轨迹。诊断记录允许有问题，但不能充当终验通过依据。
    if (hostRecord || use==ProofUse::Capture) {
        const auto shots = record["shots"].toArray();
        const auto prefix = log.chopped(5);
        if (record["offline"] != true || !record["issues"].isArray() ||
            (hostRecord && !record["issues"].toArray().isEmpty()) || assets != files || shots.isEmpty() ||
            shots.size() > 22 || shot != prefix + ".png" || shots.first().toObject()["file"] != shot ||
            shots.first().toObject()["hash"] != imageHash) return false;
        // 从已核对的主记录派生文件名，不接受记录提供的任意路径或 host 占位摘要。
        qint64 remaining = 22LL * 4 * 1024 * 1024;
        for (qsizetype i = 1; i < shots.size(); ++i) {
            const auto row = shots.at(i).toObject();
            const auto path = prefix + "-" + QString::number(i) + ".png";
            auto digest = row["hash"].toString();
            if (row["file"] != path || digest.size() != 64 ||
                !matches(directory, path, digest, remaining)) return false;
        }
        const auto trace = prefix + "-trace.json";
        auto digest = record["traceHash"].toString();
        if (record["traceFile"] != trace || digest.size() != 64 ||
            !matches(directory, trace, digest, remaining)) return false;
    }
    const auto steps = record["steps"].toArray();
    if (steps.isEmpty() || steps.size() > browserRecordSteps) return false;
    bool interacted = false;
    for (const auto &step : steps) {
        const auto action = step.toObject()["action"].toString().trimmed();
        const auto observed = step.toObject()["observed"].toString().trimmed();
        if (action.isEmpty() || observed.isEmpty() || action == observed) return false;
        if (hostRecord) {
            const auto row = step.toObject();
            if (observed.startsWith(QStringLiteral("失败 ")) || row.contains("skipped") ||
                row.contains("failureShot")) return false;
            const auto args = QJsonDocument::fromJson(action.toUtf8()).array();
            if (args.isEmpty()) continue;
            const auto op = args.first().toString();
            // 新动作的观察窗口及累计耗时必须来自同一步，不接受缺少实测时间或超时成功的记录。
            // 自动定位的滚动次数不能代替定向滚轮回执。
            // 只读宿主从当前分组派生的路径，终验与签收均复核实际字节和编码。
            if (op == "csv") {
                const auto csv=row["csv"].toObject();
                const auto path=log.chopped(5)+"-export.csv";
                auto digest=csv["hash"].toString();
                qint64 budget=256*1024;
                QByteArray data;
                if (args.size()!=2 || args.at(1).toString().isEmpty() || csv["file"]!=path ||
                    digest.size()!=64 || !matches(directory,path,digest,budget,nullptr,&data) ||
                    csv["bytes"].toInteger()!=data.size() || !csv["bom"].isBool() ||
                    csv["bom"].toBool()!=data.startsWith(QByteArray::fromHex("efbbbf")) ||
                    !data.isValidUtf8() || data.contains(char(0)) || !data.contains(',')) return false;
                interacted=true;
            }
            if (op == "insertText") {
                const auto value=args.at(2).toString();
                if (args.size()!=3 || args.at(1).toString().isEmpty() || args.at(1).toString().size()>160 ||
                    value.isEmpty() || value.size()>256 || value.contains(QChar::Null) ||
                    row["inputUnits"].toInt()!=value.size()) return false;
                interacted=true;
            }
            if (op == "wheel") {
                const auto at = row["wheelAt"].toArray();
                const int delta = args.at(2).toInt();
                if (args.size()!=3 || args.at(1).toString().isEmpty() || args.at(1).toString().size()>160 ||
                    (delta!=120 && delta!=-120) || row["deltaY"]!=delta || at.size()!=2 ||
                    at.at(0).toDouble(-1)<0 || at.at(1).toDouble(-1)<0) return false;
                interacted=true;
            }
            if (op == "waitReady") {
                if (args.size() != 3 || args.at(1).toString().isEmpty() || args.at(1).toString().size() > 160)
                    return false;
                const int budget = args.at(2).toInt(-1);
                const int windows = row["windows"].toInt();
                const int elapsed = row["elapsedMs"].toInt(-1);
                if (budget < 100 || budget > 12000 || windows < 1 || windows > (budget + 2999) / 3000 ||
                    elapsed < (windows - 1) * 3000 || elapsed > budget)
                    return false;
            }
            if (op == "click" || op == "doubleClick" || op == "holdKey" || op == "drag" || op == "key" || op == "play") interacted = true;
        }
    }
    return !hostRecord || interacted;
}
QString supplementalDigest(const QString &directory, const QString &path, QString *excerpt) {
    if (directory.isEmpty() || !validSupplementPath(path)) return {};
    QString hash = QStringLiteral("host");
    qint64 remaining = 4 * 1024 * 1024;
    return matches(directory, path, hash, remaining, excerpt) ? hash : QString{};
}
QJsonObject fileManifest(const QString &directory, const QStringList &paths) {
    if (directory.isEmpty() || paths.isEmpty() || paths.size() > graphFileLimit) return {};
    QJsonObject captured;
    qint64 remaining = 8 * 1024 * 1024;
    for (const auto &path : paths) {
        QString hash = QStringLiteral("host");
        if (!validPath(path) || !matches(directory, path, hash, remaining)) return {};
        captured[path] = hash;
    }
    return captured;
}

QString verifyDelivery(const QJsonObject &root, QJsonObject &task, const QString &directory, bool capture) {
    const auto missing = QStringLiteral("缺少有效交付证据或返工方案，请按回执格式补齐。");
    const auto &changed = fileEvidenceIssue;
    qint64 remaining = 8 * 1024 * 1024;
    auto raw = task["result"].toString().trimmed();
    if (raw.startsWith("\x60\x60\x60json\n") && raw.endsWith("\n\x60\x60\x60")) raw = raw.mid(8, raw.size()-12);
    auto parsed = QJsonDocument::fromJson(raw.toUtf8()).object();
    auto records = parsed["evidence"].toArray();
    QString error;
    // 缺证只记录缺口，不生成成功摘要。缺少文件时留给人工核对，不重复派发。
    if (parsed["decision"] == int(VerificationDecision::Missing)) {
        if (!capture || requirementVerdict(raw, false, &error).isEmpty()) return missing;
        if (parsed["need"] == int(EvidenceNeed::File)) {
            const auto manifest = deliverables(root, task);
            if (directory.isEmpty() || manifest.paths.isEmpty() || !manifest.legacy.isEmpty()) return changed;
            for (const auto &path : manifest.paths) {
                QString digest = QStringLiteral("host");
                if (!validPath(path) || !matches(directory, path, digest, remaining)) return changed;
            }
        }
        return {};
    }
    if (parsed["decision"] == 2) {
        // 单项验证不得指定其他任务，只有整体验收可以建议定向返工。
        const auto plan = requirementVerdict(raw, false, &error)["replan"].toObject();
        if (plan.isEmpty() || (plan.contains("target") && task["plan"].toObject()["key"] != "acceptance")) return missing;
        return {};
    }
    if (directory.isEmpty() || records.isEmpty() || records.size() > maxFiles) return missing;
    auto expected = deliverables(root, task);
    const bool validation = task["plan"].toObject()["key"] == "validation";
    if (validation && records.size() != 1) return missing;
    if (expected.paths.contains(QString{})) return missing;
    QSet<QString> covered;
    for (qsizetype i = 0; i < records.size(); ++i) {
        auto item = records[i].toObject();
        const auto path = item["path"].toString();
        if (!validPath(path)) return missing;
        bool claimed = expected.paths.remove(path);
        // 历史报告可能交叉引用，分别检查每个路径的归属和工作流覆盖，不能依赖回执顺序。
        for (auto it = expected.legacy.cbegin(); it != expected.legacy.cend(); ++it) {
            const QRegularExpression match(QStringLiteral("(?<![\\w./-])") + QRegularExpression::escape(path) +
                                           QStringLiteral("(?![\\w./-])"));
            if (match.match(it.value()).hasMatch()) {
                claimed = true;
                covered.insert(it.key());
            }
        }
        if (!claimed) return missing;
        auto digest = item["sha256"].toString();
        if ((!capture && digest == "host") || !matches(directory, path, digest, remaining)) return changed;
        item["sha256"] = digest;
        records[i] = item;
    }
    if (!expected.paths.isEmpty() || covered.size() != expected.legacy.size()) return missing;
    parsed["evidence"] = records;
    const auto canonical = QString::fromUtf8(QJsonDocument(parsed).toJson(QJsonDocument::Compact));
    if (requirementVerdict(canonical, false, &error).isEmpty()) return missing;
    if (capture) {
        // 原回复只以摘要保留匹配关系。消息卡仍须精确归属到本轮，展示采用宿主核验后的结果。
        task["receiptDigest"] = QString::fromLatin1(QCryptographicHash::hash(
            task["result"].toString().trimmed().toUtf8(), QCryptographicHash::Sha256).toHex());
        task["result"] = canonical;
    }
    return {};
}
}
