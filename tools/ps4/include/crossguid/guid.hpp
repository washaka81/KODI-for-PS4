/*
 * Header-only CrossGUID replacement for the PS4 port.
 *
 * Kodi includes <crossguid/guid.hpp> and calls xg::newGuid().str() when
 * HAVE_NEW_CROSSGUID is defined.  The PS4 port disables the upstream
 * CrossGUID dependency build, and the OpenOrbis SDK does not ship the header,
 * so setup-m1-deps.sh installs this file into the SDK include tree.
 */
#pragma once
#ifndef CROSSGUID_GUID_HPP
#define CROSSGUID_GUID_HPP

#include <array>
#include <cstddef>
#include <cstdint>
#include <random>
#include <string>

namespace xg
{
class Guid
{
public:
  using GuidBytes = std::array<uint8_t, 16>;

  Guid() { m_bytes.fill(0); }
  explicit Guid(const GuidBytes& bytes) : m_bytes(bytes) {}
  explicit Guid(const std::string& text)
  {
    m_bytes.fill(0);
    parse(text);
  }

  const GuidBytes& bytes() const { return m_bytes; }

  bool isValid() const
  {
    for (uint8_t byte : m_bytes)
    {
      if (byte != 0)
        return true;
    }
    return false;
  }

  std::string str() const
  {
    static const char hex[] = "0123456789abcdef";
    std::string out;
    out.reserve(36);
    for (size_t i = 0; i < m_bytes.size(); ++i)
    {
      if (i == 4 || i == 6 || i == 8 || i == 10)
        out.push_back('-');
      out.push_back(hex[(m_bytes[i] >> 4) & 0x0F]);
      out.push_back(hex[m_bytes[i] & 0x0F]);
    }
    return out;
  }

  bool operator==(const Guid& other) const { return m_bytes == other.m_bytes; }
  bool operator!=(const Guid& other) const { return m_bytes != other.m_bytes; }
  bool operator<(const Guid& other) const { return m_bytes < other.m_bytes; }

private:
  static int hexValue(char c)
  {
    if (c >= '0' && c <= '9')
      return c - '0';
    if (c >= 'a' && c <= 'f')
      return c - 'a' + 10;
    if (c >= 'A' && c <= 'F')
      return c - 'A' + 10;
    return -1;
  }

  void parse(const std::string& text)
  {
    size_t out = 0;
    int high = -1;
    for (char c : text)
    {
      if (c == '-' || c == '{' || c == '}')
        continue;
      const int value = hexValue(c);
      if (value < 0)
      {
        m_bytes.fill(0);
        return;
      }
      if (high < 0)
      {
        high = value;
      }
      else
      {
        if (out >= m_bytes.size())
        {
          m_bytes.fill(0);
          return;
        }
        m_bytes[out++] = static_cast<uint8_t>((high << 4) | value);
        high = -1;
      }
    }
    if (out != m_bytes.size() || high >= 0)
      m_bytes.fill(0);
  }

  GuidBytes m_bytes{};
};

inline Guid newGuid()
{
  Guid::GuidBytes bytes{};
  std::random_device device;
  const uint64_t seed =
      (static_cast<uint64_t>(device()) << 32) ^ static_cast<uint64_t>(device());
  std::mt19937_64 generator(seed);
  for (size_t offset = 0; offset < bytes.size(); offset += 8)
  {
    const uint64_t value = generator();
    for (size_t i = 0; i < 8 && offset + i < bytes.size(); ++i)
      bytes[offset + i] = static_cast<uint8_t>((value >> (8 * i)) & 0xFF);
  }
  // RFC 4122 version 4 and variant 1.
  bytes[6] = static_cast<uint8_t>((bytes[6] & 0x0F) | 0x40);
  bytes[8] = static_cast<uint8_t>((bytes[8] & 0x3F) | 0x80);
  return Guid(bytes);
}
} // namespace xg

#endif // CROSSGUID_GUID_HPP
