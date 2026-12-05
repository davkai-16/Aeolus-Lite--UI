#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
Swift 源码静态预检（无需 Xcode / macOS）。
能抓：括号/引号配对、未闭合注释等语法层面的低级错误。
不能抓：类型错误、API 是否存在、SwiftUI 签名（这些必须真编译）。

用法：
    python3 scripts/swift_syntax_check.py
"""
import glob
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def check(path):
    s = open(path, encoding="utf-8").read()
    stack = []
    pairs = {")": "(", "]": "[", "}": "{"}
    i, line = 0, 1
    in_line_comment = in_block = in_str = esc = False
    while i < len(s):
        c = s[i]
        nxt = s[i + 1] if i + 1 < len(s) else ""
        if c == "\n":
            line += 1
            in_line_comment = False
        if in_line_comment:
            i += 1
            continue
        if in_block:
            if c == "/" and nxt == "*":
                in_block += 1
                i += 2
                continue
            if c == "*" and nxt == "/":
                in_block -= 1
                i += 2
                continue
            i += 1
            continue
        if in_str:
            if esc:
                esc = False
            elif c == "\\":
                esc = True
            elif c == '"':
                in_str = False
            i += 1
            continue
        if c == "/" and nxt == "/":
            in_line_comment = True
            i += 2
            continue
        if c == "/" and nxt == "*":
            in_block = 1
            i += 2
            continue
        if c == '"':
            in_str = True
            i += 1
            continue
        if c in "([{":
            stack.append((c, line))
        elif c in ")]}":
            if not stack or stack[-1][0] != pairs[c]:
                return f"✗ {path}:{line} 括号不匹配 '{c}'"
            stack.pop()
        i += 1
    if in_str:
        return f"✗ {path} 结尾有未闭合字符串"
    if in_block:
        return f"✗ {path} 结尾有未闭合块注释"
    if stack:
        return f"✗ {path} 未闭合括号 {stack[-3:]}"
    return None


def main():
    files = sorted(glob.glob(os.path.join(ROOT, "AeolusLite", "**", "*.swift"), recursive=True))
    errs = [r for f in files if (r := check(f))]
    print(f"检查 {len(files)} 个 Swift 文件…")
    if errs:
        print("\n".join(errs))
        sys.exit(1)
    print("✓ 括号/引号/注释配对检查全部通过（不代表类型检查通过）")


if __name__ == "__main__":
    main()
