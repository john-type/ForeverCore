#include "WoWEditorProtocol.h"

#include <cassert>
#include <cstdint>
#include <random>
#include <string>

int main()
{
    std::mt19937 random(1042);
    for (unsigned iteration = 0; iteration < 60000; ++iteration)
    {
        std::string data;
        if (iteration % 3 == 0)
            data = "Q|1|fedc1234|";
        else if (iteration % 3 == 1)
            data = "Q|";

        auto const length = random() % 300;
        for (unsigned i = 0; i < length; ++i)
            data.push_back(static_cast<char>(random() & 0xff));

        auto request = WoWEditor::ParseRequest(data);
        if (!request)
            continue;

        auto const reply = WoWEditor::GetReply(*request, iteration % 7 != 0, iteration % 2 == 0);
        auto const wire = WoWEditor::FormatReply(*request, reply);
        assert(wire.starts_with("R|1|") && wire.size() <= 255);
    }
}
