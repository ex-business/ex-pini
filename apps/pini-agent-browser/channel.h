#pragma once
#include <QJsonObject>
#include <QObject>
class Channel final : public QObject {
  Q_OBJECT
public:
  explicit Channel(QObject *parent = nullptr) : QObject(parent) {}
  void start();
  void send(const QJsonObject &message);
signals:
  void received(QJsonObject message);

private:
  void readPipe();
  QByteArray buffer;
};
