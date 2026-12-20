#pragma once
#include <QObject>
#include <functional>
namespace exagent::runtime::desktop {
class Client final : public QObject {
public:
  explicit Client(QObject *parent = nullptr);
  ~Client() override;
  QObject *attach(const QString &profile);
  void bind(QObject *root);
  QVariant call(QVariantList request);

private:
  struct State;
  std::unique_ptr<State> d;
};
} // namespace exagent::runtime::desktop
