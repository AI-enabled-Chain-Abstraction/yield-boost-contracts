#!/bin/bash

# 测试覆盖率分析脚本

set -e

echo "🧪 Running test coverage analysis..."
echo ""

# 运行覆盖率分析
forge coverage --report lcov

echo ""
echo "✅ Coverage report generated: lcov.info"
echo ""

# 检查是否安装了 genhtml
if command -v genhtml &> /dev/null; then
    echo "📊 Generating HTML report..."
    genhtml lcov.info -o coverage --branch-coverage --quiet
    echo "✅ HTML report generated in: coverage/"
    echo ""
    echo "📖 Open the report with:"
    echo "   open coverage/index.html"
else
    echo "ℹ️  Install lcov to generate HTML reports:"
    echo "   brew install lcov"
    echo ""
    echo "📖 Then run:"
    echo "   genhtml lcov.info -o coverage --branch-coverage"
    echo "   open coverage/index.html"
fi

echo ""
echo "📈 Coverage summary:"
forge coverage --report summary
