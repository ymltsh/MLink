#include "network_interfaces.h"

#include <winsock2.h>
#include <ws2ipdef.h>
#include <iphlpapi.h>
#include <netioapi.h>

#include <string>
#include <vector>

namespace {
std::string Utf8(const wchar_t* value) {
  if (!value || !*value) return {};
  const int size = WideCharToMultiByte(CP_UTF8, 0, value, -1, nullptr, 0,
                                     nullptr, nullptr);
  if (size <= 1) return {};
  std::string text(static_cast<size_t>(size), '\0');
  WideCharToMultiByte(CP_UTF8, 0, value, -1, text.data(), size, nullptr, nullptr);
  text.pop_back();
  return text;
}
}  // namespace

flutter::EncodableList ReadNetworkInterfaces(uint32_t* error) {
  ULONG size = 16384;
  ULONG status = ERROR_BUFFER_OVERFLOW;
  std::vector<BYTE> buffer;
  IP_ADAPTER_ADDRESSES* adapters = nullptr;
  const ULONG flags = GAA_FLAG_INCLUDE_GATEWAYS | GAA_FLAG_SKIP_ANYCAST |
                      GAA_FLAG_SKIP_MULTICAST | GAA_FLAG_SKIP_DNS_SERVER;
  for (int attempt = 0; attempt < 3 && status == ERROR_BUFFER_OVERFLOW; ++attempt) {
    if (size > 4 * 1024 * 1024) {
      *error = ERROR_NOT_ENOUGH_MEMORY;
      return {};
    }
    buffer.resize(size);
    adapters = reinterpret_cast<IP_ADAPTER_ADDRESSES*>(buffer.data());
    status = GetAdaptersAddresses(AF_INET, flags, nullptr, adapters, &size);
  }
  *error = status == ERROR_NO_DATA ? NO_ERROR : status;
  if (status != NO_ERROR) return {};

  flutter::EncodableList entries;
  for (auto* adapter = adapters; adapter; adapter = adapter->Next) {
    MIB_IF_ROW2 row{};
    row.InterfaceLuid = adapter->Luid;
    const bool metadata_ok = GetIfEntry2(&row) == NO_ERROR;
    const bool hardware = metadata_ok &&
        row.InterfaceAndOperStatusFlags.HardwareInterface &&
        !row.InterfaceAndOperStatusFlags.FilterInterface;
    for (auto* unicast = adapter->FirstUnicastAddress; unicast;
         unicast = unicast->Next) {
      if (!unicast->Address.lpSockaddr ||
          unicast->Address.lpSockaddr->sa_family != AF_INET ||
          unicast->DadState != IpDadStatePreferred) continue;
      const auto* address = reinterpret_cast<const sockaddr_in*>(
          unicast->Address.lpSockaddr);
      const auto* octets = reinterpret_cast<const uint8_t*>(&address->sin_addr);
      const std::string ip = std::to_string(octets[0]) + "." +
          std::to_string(octets[1]) + "." + std::to_string(octets[2]) +
          "." + std::to_string(octets[3]);
      using flutter::EncodableValue;
      entries.emplace_back(flutter::EncodableMap{
        {EncodableValue("index"), EncodableValue(static_cast<int64_t>(adapter->IfIndex))},
        {EncodableValue("name"), EncodableValue(Utf8(adapter->FriendlyName))},
        {EncodableValue("description"), EncodableValue(Utf8(adapter->Description))},
        {EncodableValue("address"), EncodableValue(ip)},
        {EncodableValue("prefixLength"), EncodableValue(static_cast<int32_t>(unicast->OnLinkPrefixLength))},
        {EncodableValue("type"), EncodableValue(static_cast<int64_t>(adapter->IfType))},
        {EncodableValue("up"), EncodableValue(adapter->OperStatus == IfOperStatusUp)},
        {EncodableValue("hardware"), EncodableValue(hardware)},
        {EncodableValue("hasGateway"), EncodableValue(adapter->FirstGatewayAddress != nullptr)},
        {EncodableValue("metric"), EncodableValue(static_cast<int64_t>(adapter->Ipv4Metric))},
      });
    }
  }
  return entries;
}
