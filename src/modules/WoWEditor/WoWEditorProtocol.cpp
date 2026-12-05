#include "WoWEditorProtocol.h"
#include <algorithm>

namespace WoWEditor
{
namespace
{
constexpr std::string_view ProtocolVersion = "1";
constexpr std::string_view ModuleVersion = "0.1.0";
constexpr std::size_t MaxRequestLength = 64;

bool IsRequestId(std::string_view id)
{
    return id.size() == 8 && std::ranges::all_of(id, [](char c)
    {
        return (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f');
    });
}
}

std::optional<Request> ParseRequest(std::string_view payload)
{
    constexpr std::string_view requestPrefix = "Q|";
    if (!payload.starts_with(requestPrefix))
        return std::nullopt;

    bool const tooLong = payload.size() > MaxRequestLength;
    std::string_view fields = payload.substr(requestPrefix.size(), MaxRequestLength - requestPrefix.size());
    std::size_t const versionEnd = fields.find('|');
    if (versionEnd == std::string_view::npos)
        return std::nullopt;

    std::string_view const version = fields.substr(0, versionEnd);
    fields.remove_prefix(versionEnd + 1);
    std::size_t const idEnd = fields.find('|');
    if (tooLong && idEnd == std::string_view::npos)
        return std::nullopt;

    std::string_view const id = fields.substr(0, idEnd);
    if (!IsRequestId(id))
        return std::nullopt;

    if (tooLong || idEnd == std::string_view::npos || version.empty() ||
        !std::ranges::all_of(version, [](char c) { return c >= '0' && c <= '9'; }))
        return Request{ id, {}, "BAD_REQUEST" };

    std::string_view const operation = fields.substr(idEnd + 1);
    if (operation.empty() || !std::ranges::all_of(operation, [](char c) { return (c >= 'A' && c <= 'Z') || c == '_'; }))
        return Request{ id, {}, "BAD_REQUEST" };

    if (version != ProtocolVersion)
        return Request{ id, {}, "VERSION_MISMATCH" };

    return Request{ id, operation, {} };
}

Reply GetReply(Request const& request, bool enabled, bool authorized)
{
    if (!enabled)
        return { false, "DISABLED" };
    if (!authorized)
        return { false, "FORBIDDEN" };
    if (!request.Error.empty())
        return { false, request.Error };

    if (request.Operation == "HELLO")
        return { true, "HELLO" };
    if (request.Operation == "PING")
        return { true, "PONG" };
    if (request.Operation == "GET_CAPABILITIES")
        return { true, "HELLO,PING,GET_CAPABILITIES" };

    return { false, "UNKNOWN_OPERATION" };
}

std::string FormatReply(Request const& request, Reply const& reply)
{
    std::string text = "R|";
    text.append(ProtocolVersion).append("|").append(request.Id);
    text.append(reply.Ok ? "|OK|" : "|ERR|").append(ModuleVersion).append("|").append(reply.Value);
    return text;
}
}
