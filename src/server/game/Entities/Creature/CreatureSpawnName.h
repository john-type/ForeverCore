#ifndef TRINITYCORE_CREATURE_SPAWN_NAME_H
#define TRINITYCORE_CREATURE_SPAWN_NAME_H

#include <cstddef>
#include <cstdint>
#include <string_view>
#include <vector>

namespace CreatureSpawnName
{
inline constexpr std::int32_t FirstRecordId = 12000;
inline constexpr std::int32_t LastRecordId = 32767;
inline constexpr std::size_t MaxLength = 48;
inline constexpr std::uint32_t TableHash = 0xBCEAB606;

constexpr bool IsValid(std::string_view name)
{
    if (name.empty() || name.size() > MaxLength || name.front() == ' ' || name.back() == ' ')
        return false;

    bool hasLetter = false;
    for (char character : name)
    {
        if ((character >= 'A' && character <= 'Z') || (character >= 'a' && character <= 'z'))
            hasLetter = true;
        else if (character != ' ' && character != '\'' && character != '-')
            return false;
    }
    return hasLetter;
}

inline std::vector<std::uint8_t> EncodeHotfix(std::string_view name)
{
    // The record ID is in the hotfix envelope. The body is the name, its terminator,
    // an empty title, and the little-endian 32-bit flags field set to zero.
    std::vector<std::uint8_t> content(name.begin(), name.end());
    content.resize(name.size() + 2 + sizeof(std::int32_t), 0);
    return content;
}
}

#endif
