#ifndef WOW_EDITOR_CATALOG_MOCKS_H
#define WOW_EDITOR_CATALOG_MOCKS_H

#include <codecvt>
#include <cstdint>
#include <locale>
#include <stdexcept>
#include <string>
#include <string_view>
#include <unordered_map>
#include <unordered_set>
#include <vector>

using uint32 = std::uint32_t;
using LocaleConstant = std::size_t;

struct CreatureModel
{
    uint32 CreatureDisplayID;
};

struct CreatureTemplate
{
    std::string Name;
    std::string SubName;
    uint32 type = 0;
    uint32 Classification = 0;
    uint32 faction = 0;
    std::vector<CreatureModel> Models;
};

struct CreatureLocale
{
    std::vector<std::string> Name;
    std::vector<std::string> Title;
};

using CreatureTemplateContainer = std::unordered_map<uint32, CreatureTemplate>;

struct ObjectMgr
{
    CreatureTemplateContainer const& GetCreatureTemplates() const { return Templates; }
    CreatureTemplate const* GetCreatureTemplate(uint32 entry) const
    {
        auto it = Templates.find(entry);
        return it == Templates.end() ? nullptr : &it->second;
    }
    CreatureLocale const* GetCreatureLocale(uint32 entry) const
    {
        auto it = Locales.find(entry);
        return it == Locales.end() ? nullptr : &it->second;
    }
    static std::string_view GetLocaleString(std::vector<std::string> const& values, LocaleConstant locale)
    {
        return locale < values.size() ? std::string_view(values[locale]) : std::string_view{};
    }
    static void GetLocaleString(std::vector<std::string> const& values, LocaleConstant locale, std::string_view& result)
    {
        if (auto value = GetLocaleString(values, locale); !value.empty())
            result = value;
    }

    CreatureTemplateContainer Templates;
    std::unordered_map<uint32, CreatureLocale> Locales;
};

inline ObjectMgr TestObjectMgr;
inline ObjectMgr* sObjectMgr = &TestObjectMgr;

struct DisplayInfoStore
{
    bool LookupEntry(uint32 display) const { return ValidIDs.contains(display); }

    std::unordered_set<uint32> ValidIDs;
};

inline DisplayInfoStore sCreatureDisplayInfoStore;

struct WorldSession
{
    LocaleConstant GetSessionDbLocaleIndex() const { return Locale; }

    LocaleConstant Locale = 1;
};

struct Player
{
    WorldSession* GetSession() { return &Session; }

    WorldSession Session;
};

inline bool Utf8toWStr(std::string_view text, std::wstring& result)
{
    try
    {
        std::wstring_convert<std::codecvt_utf8<wchar_t>> converter;
        result = converter.from_bytes(text.data(), text.data() + text.size());
        return converter.converted() == text.size();
    }
    catch (std::range_error const&)
    {
        return false;
    }
}

inline void wstrToLower(std::wstring& text)
{
    for (wchar_t& letter : text)
        if ((letter >= L'A' && letter <= L'Z') || (letter >= 0x00C0 && letter <= 0x00D6) ||
            (letter >= 0x00D8 && letter <= 0x00DE))
            letter += 0x0020;
}

inline bool Utf8FitTo(std::string_view text, std::wstring_view search)
{
    std::wstring decoded;
    if (!Utf8toWStr(text, decoded))
        return false;

    wstrToLower(decoded);
    return decoded.find(search) != std::wstring::npos;
}

#endif
