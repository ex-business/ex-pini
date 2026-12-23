#include "codex_connection.h"
#include <QJsonDocument>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QSaveFile>
#include <QStandardPaths>
namespace exagent::codex {
Connection::Connection(QObject *parent)
    : QObject(parent)
{
    connect(&m_process, &QProcess::started, this, &Connection::ready);
    connect(&m_process, &QProcess::readyReadStandardOutput, this, &Connection::readFrames);
    connect(&m_process, &QProcess::errorOccurred, this, [this](QProcess::ProcessError e) {
        if (e == QProcess::FailedToStart)
            emit failure(QStringLiteral("无法启动 Codex CLI。"));
    });
    connect(&m_process, &QProcess::finished, this, [this] {
        readFrames();
        emit failure(QStringLiteral("Codex 进程已退出，当前运行结果需核对。"));
    });
}
Connection::~Connection()
{
    m_process.disconnect(this);
    m_process.closeWriteChannel();
    if (m_process.state() != QProcess::NotRunning && !m_process.waitForFinished(300)) {
        m_process.kill();
        m_process.waitForFinished(1000);
    }
}
void Connection::start(Account account, const QString &cwd, const QString &home, bool teamMode)
{
    QString error;
    if (!prepare(m_process, account, &error, home)) {
        emit failure(error);
        return;
    }
    m_process.setWorkingDirectory(cwd);
    auto arguments=accountArguments(account);
    // 插件注册发生在 app-server 启动阶段，团队隔离必须在进程级生效，不能只覆盖 thread/start。
    QString frozenSkills;
    if(teamMode){
        const auto directory=QStandardPaths::writableLocation(QStandardPaths::AppDataLocation)+"/micro-teams/engine";
        if(QFileInfo(directory).isSymLink()||!QDir().mkpath(directory)){emit failure(QStringLiteral("无法准备团队技能提供方目录。"));return;}
        frozenSkills=directory+"/host-owned-v1.json";
        if(QFileInfo(frozenSkills).isSymLink()){emit failure(QStringLiteral("团队技能提供方不允许符号链接。"));return;}
        if(QFileInfo::exists(frozenSkills)){
            QFile file(frozenSkills);
            if(!file.open(QIODevice::ReadOnly)||file.read(64)!=QByteArray("{\"skills\":[]}")){emit failure(QStringLiteral("团队技能提供方内容不一致，已停止启动。"));return;}
        }else{
            QSaveFile file(frozenSkills);file.setDirectWriteFallback(false);
            if(!file.open(QIODevice::WriteOnly)||!file.setPermissions(QFile::ReadOwner|QFile::WriteOwner)||file.write("{\"skills\":[]}")!=13||!file.commit()){emit failure(QStringLiteral("团队技能提供方保存失败。"));return;}
        }
        // 已核验的职位技能由宿主写入本轮上下文。冻结提供方避免再发现账号全局技能。
        arguments<<"-c"<<"features.plugins=false"<<"-c"<<"features.apps=false"
        <<"-c"<<"features.remote_plugin=false"<<"-c"<<"features.skip_host_skill_discovery=true"
        <<"-c"<<"skills.include_instructions=false"<<"-c"<<"skills.bundled.enabled=false";
    }
    m_process.setArguments(arguments + QStringList { "app-server", "--listen", "stdio://" });
    if(teamMode)m_process.setArguments(m_process.arguments()+QStringList{"--cloud-skills-snapshot",frozenSkills});
    if(!home.isEmpty())m_process.setArguments(QStringList{"-c",R"(cli_auth_credentials_store="file")"}+m_process.arguments());
    m_process.start();
}
bool Connection::closeBeforeDispatch()
{
    // 仅回收尚未发送任务的独占握手进程。必须确认退出并清空旧管道才能重连。
    const QSignalBlocker blocker(m_process);
    m_process.closeWriteChannel();
    if (m_process.state() != QProcess::NotRunning && !m_process.waitForFinished(300)) {
        m_process.kill();
        if (!m_process.waitForFinished(1000)) return false;
    }
    m_process.readAllStandardOutput();
    m_buffer.clear();
    return m_process.state() == QProcess::NotRunning;
}
bool Connection::send(const QJsonObject &frame)
{
    const auto data = QJsonDocument(frame).toJson(QJsonDocument::Compact) + '\n';
    return m_process.state() == QProcess::Running && m_process.write(data) == data.size();
}
void Connection::readFrames()
{
    // 限制单行大小，同时允许一次系统读取含有多条完整通知。
    constexpr int limit = 16 * 1024 * 1024;
    while (m_process.bytesAvailable()) {
        m_buffer += m_process.read(65536);
        qsizetype pos;
        while ((pos = m_buffer.indexOf('\n')) != -1) {
            const auto frameData = m_buffer.left(pos).trimmed();
            m_buffer.remove(0, pos + 1);
            if (frameData.isEmpty())
                continue;
            const auto doc = QJsonDocument::fromJson(frameData);
            if (pos > limit || !doc.isObject()) {
                emit failure(QStringLiteral("Codex 协议帧无效。"));
                return;
            }
            emit frame(doc.object());
        }
        if (m_buffer.size() > limit) {
            emit failure(QStringLiteral("Codex 单条协议帧超过容量。"));
            return;
        }
    }
}
}
