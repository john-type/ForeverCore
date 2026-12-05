#include "WoWEditorProtocol.h"

#include <iostream>

int main(int argc, char const* argv[])
{
    if (argc != 4)
        return 1;

    auto const request = WoWEditor::ParseRequest(argv[3]);
    if (!request)
        return 1;

    auto const reply = WoWEditor::GetReply(*request, std::string_view(argv[1]) == "enabled", std::string_view(argv[2]) == "gm");
    std::cout << WoWEditor::FormatReply(*request, reply) << '\n';
}
