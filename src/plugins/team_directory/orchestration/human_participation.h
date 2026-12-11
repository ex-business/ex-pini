#pragma once
#include <QJsonObject>
namespace exagent::teams::orchestration {
enum class ParticipationKind : int { Review = 1, Acceptance = 2, Approval = 3, Information = 4, Choice = 5 };
bool validInformationRequest(const QJsonObject &request);
enum class ParticipationState : int { Waiting = 0, Queued = 1, Processing = 2, Handled = 3, Stale = 4, Failed = 5 };
enum class ParticipationPolicy : int { WaitForBranch = 1, ContinueIndependent = 2 };
enum class ParticipationDecision : int { Clarify = 0, Accept = 1, Rework = 2 };
QJsonObject participationRecord(const QJsonObject &root,const QJsonObject &request);
QString graphParticipationSource(const QJsonObject &run,const QJsonObject &token,const QString &binding);
QString participationSourceDigest(const QJsonObject &task);
bool validParticipations(const QJsonObject &root);
QJsonObject participationVerdict(const QString &text, const QString &request, QString *error);
}
