#pragma once

#include <cctype>
#include <cstdlib>
#include <fstream>
#include <map>
#include <sstream>
#include <stdexcept>
#include <string>
#include <variant>
#include <vector>

namespace mini_json {

struct Value;
using Object = std::map<std::string, Value>;
using Array = std::vector<Value>;

struct Value {
    using Storage = std::variant<std::nullptr_t, bool, double, std::string, Array, Object>;
    Storage data = nullptr;

    bool is_null() const { return std::holds_alternative<std::nullptr_t>(data); }
    bool is_bool() const { return std::holds_alternative<bool>(data); }
    bool is_number() const { return std::holds_alternative<double>(data); }
    bool is_string() const { return std::holds_alternative<std::string>(data); }
    bool is_array() const { return std::holds_alternative<Array>(data); }
    bool is_object() const { return std::holds_alternative<Object>(data); }

    double as_number(double def = 0.0) const {
        return is_number() ? std::get<double>(data) : def;
    }
    std::string as_string(const std::string& def = "") const {
        return is_string() ? std::get<std::string>(data) : def;
    }
    const Array& as_array() const {
        static const Array empty;
        return is_array() ? std::get<Array>(data) : empty;
    }
    const Object& as_object() const {
        static const Object empty;
        return is_object() ? std::get<Object>(data) : empty;
    }
    const Value& get(const std::string& key) const {
        static const Value null_val;
        if (!is_object()) return null_val;
        const auto& obj = std::get<Object>(data);
        auto it = obj.find(key);
        return (it != obj.end()) ? it->second : null_val;
    }
    bool has(const std::string& key) const {
        if (!is_object()) return false;
        const auto& obj = std::get<Object>(data);
        return obj.find(key) != obj.end();
    }
};

class Parser {
    const std::string& s_;
    size_t pos_ = 0;

    void skip_ws() {
        while (pos_ < s_.size() && std::isspace(static_cast<unsigned char>(s_[pos_]))) ++pos_;
    }

    char peek() {
        skip_ws();
        return (pos_ < s_.size()) ? s_[pos_] : '\0';
    }

    std::string parse_string() {
        skip_ws();
        if (pos_ >= s_.size() || s_[pos_] != '"') throw std::runtime_error("Expected '\"' in JSON");
        ++pos_;
        std::string out;
        while (pos_ < s_.size()) {
            char c = s_[pos_++];
            if (c == '"') return out;
            if (c == '\\' && pos_ < s_.size()) {
                char e = s_[pos_++];
                switch (e) {
                    case '"': out.push_back('"'); break;
                    case '\\': out.push_back('\\'); break;
                    case '/': out.push_back('/'); break;
                    case 'n': out.push_back('\n'); break;
                    case 'r': out.push_back('\r'); break;
                    case 't': out.push_back('\t'); break;
                    case 'u':
                        if (pos_ + 4 <= s_.size()) pos_ += 4;
                        out.push_back('?');
                        break;
                    default: out.push_back(e); break;
                }
            } else {
                out.push_back(c);
            }
        }
        throw std::runtime_error("Unterminated string in JSON");
    }

    double parse_number() {
        skip_ws();
        const char* start = s_.c_str() + pos_;
        char* end = nullptr;
        double v = std::strtod(start, &end);
        if (end == start) throw std::runtime_error("Invalid number in JSON");
        pos_ = static_cast<size_t>(end - s_.c_str());
        return v;
    }

    Array parse_array() {
        skip_ws();
        ++pos_; // '['
        Array arr;
        if (peek() == ']') { ++pos_; return arr; }
        while (true) {
            arr.push_back(parse_value());
            char c = peek();
            if (c == ',') { ++pos_; continue; }
            if (c == ']') { ++pos_; break; }
            throw std::runtime_error("Expected ',' or ']' in JSON array");
        }
        return arr;
    }

    Object parse_object() {
        skip_ws();
        ++pos_; // '{'
        Object obj;
        if (peek() == '}') { ++pos_; return obj; }
        while (true) {
            std::string key = parse_string();
            if (peek() != ':') throw std::runtime_error("Expected ':' in JSON object");
            ++pos_;
            obj[key] = parse_value();
            char c = peek();
            if (c == ',') { ++pos_; continue; }
            if (c == '}') { ++pos_; break; }
            throw std::runtime_error("Expected ',' or '}' in JSON object");
        }
        return obj;
    }

public:
    explicit Parser(const std::string& s) : s_(s) {}

    Value parse_value() {
        char c = peek();
        Value v;
        if (c == '{') { v.data = parse_object(); return v; }
        if (c == '[') { v.data = parse_array(); return v; }
        if (c == '"') { v.data = parse_string(); return v; }
        if (c == 't' && s_.compare(pos_, 4, "true") == 0) { pos_ += 4; v.data = true; return v; }
        if (c == 'f' && s_.compare(pos_, 5, "false") == 0) { pos_ += 5; v.data = false; return v; }
        if (c == 'n' && s_.compare(pos_, 4, "null") == 0) { pos_ += 4; v.data = nullptr; return v; }
        if (c == '-' || std::isdigit(static_cast<unsigned char>(c))) { v.data = parse_number(); return v; }
        throw std::runtime_error("Unexpected token in JSON");
    }
};

inline Value parse_file(const std::string& path) {
    std::ifstream ifs(path, std::ios::binary);
    if (!ifs) throw std::runtime_error("Cannot open JSON file: " + path);
    std::ostringstream oss;
    oss << ifs.rdbuf();
    std::string text = oss.str();
    // Strip UTF-8 BOM if present
    if (text.size() >= 3 && static_cast<uint8_t>(text[0]) == 0xEF &&
        static_cast<uint8_t>(text[1]) == 0xBB && static_cast<uint8_t>(text[2]) == 0xBF) {
        text.erase(0, 3);
    }
    Parser p(text);
    return p.parse_value();
}

} // namespace mini_json
