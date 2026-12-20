#pragma once
namespace exagent::control {
class Host;
}
namespace exagent::runtime::desktop {
bool projectBlocked();
bool serve(control::Host &host);
} // namespace exagent::runtime::desktop
