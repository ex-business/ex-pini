#pragma once

namespace exagent::teams::deliveryPlan {
// 新授权批次最多三轮自动补证。老批次未声明额度，仍按原来的一轮执行。
inline constexpr int webSupplementLimit = 3;
inline constexpr int webMinWidth = 320;
inline constexpr int webMaxWidth = 2048;
inline constexpr int webMinHeight = 480;
inline constexpr int webMaxHeight = 1200;
}
