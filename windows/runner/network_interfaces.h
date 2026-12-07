#ifndef RUNNER_NETWORK_INTERFACES_H_
#define RUNNER_NETWORK_INTERFACES_H_

#include <flutter/encodable_value.h>
#include <cstdint>

// 只读取本机接口元数据，不发起网络探测。
flutter::EncodableList ReadNetworkInterfaces(uint32_t* error);

#endif  // RUNNER_NETWORK_INTERFACES_H_
