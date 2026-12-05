#ifndef WOW_EDITOR_PROTOCOL_H
#define WOW_EDITOR_PROTOCOL_H

#include <optional>
#include <string>
#include <string_view>

namespace WoWEditor
{
inline constexpr std::string_view Prefix = "WoWEditor";

struct Request
{
    std::string_view Id;
    std::string_view Operation;
    std::string_view Error;
};

struct Reply
{
    bool Ok;
    std::string_view Value;
};

// Returned views refer to the caller's payload or to fixed protocol strings.
std::optional<Request> ParseRequest(std::string_view payload);
Reply GetReply(Request const& request, bool enabled, bool authorized);
std::string FormatReply(Request const& request, Reply const& reply);
}

#endif
