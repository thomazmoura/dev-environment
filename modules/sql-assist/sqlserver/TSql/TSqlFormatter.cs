// What the formatter (../../common/Formatting) needs of T-SQL, from ScriptDom: its tokens, and
// where its queries are. T-SQL needs no ';' between statements, so only the parser can tell. A
// statement that doesn't parse has none.
using Microsoft.SqlServer.TransactSql.ScriptDom;

namespace SqlAssist.SqlServer.TSql;

public sealed class TSqlFormatter : Formatter
{
    protected override bool TSql => true;

    protected override List<SqlToken> Tokens(string text)
    {
        var tokens = new List<SqlToken>();
        foreach (var t in Parsing.Parser.GetTokenStream(new StringReader(text), out _))
        {
            if (t.TokenType is TSqlTokenType.WhiteSpace or TSqlTokenType.SingleLineComment
                or TSqlTokenType.MultilineComment or TSqlTokenType.EndOfFile) continue;
            int end = t.Offset + t.Text.Length;
            // >=, <>, !=...: two tokens to ScriptDom
            if (t.Text is "=" or ">" or "<" && tokens.Count > 0 && tokens[^1] is { Text: "<" or ">" or "!" } first && first.End == t.Offset)
            {
                tokens[^1] = first with { End = end, Text = first.Text + t.Text };
                continue;
            }
            bool word = char.IsLetter(t.Text[0]) || t.Text[0] is '_' or '#';
            var kind = t.TokenType switch
            {
                TSqlTokenType.QuotedIdentifier => SqlKind.Quoted,
                TSqlTokenType.AsciiStringLiteral or TSqlTokenType.UnicodeStringLiteral or TSqlTokenType.AsciiStringOrQuotedIdentifier
                    or TSqlTokenType.Integer or TSqlTokenType.Numeric or TSqlTokenType.Real or TSqlTokenType.Money
                    or TSqlTokenType.HexLiteral or TSqlTokenType.Variable => SqlKind.Value,
                _ => word ? SqlKind.Word : t.Text[0] is '$' or '@' ? SqlKind.Value : SqlKind.Symbol,
            };
            tokens.Add(new SqlToken(t.Offset, end, t.Text, kind, kind == SqlKind.Word && t.TokenType != TSqlTokenType.Identifier));
        }
        return tokens;
    }

    protected override (List<Query> Queries, int Unread) Queries(string text, List<SqlToken> tokens)
    {
        var queries = new List<Query>();
        int unread = 0;
        foreach (var (start, end) in Parsing.Batches(text).SelectMany(b => b.Statements))
        {
            var script = Parsing.Parser.Parse(new StringReader(text[start..end]), out var errors) as TSqlScript;
            if (errors.Count > 0 || script == null) { unread++; continue; }
            var found = new Found();
            script.Accept(found);
            var functions = found.Functions.Select(f => start + f).ToHashSet();
            queries.AddRange(found.Queries.OrderBy(q => q.StartOffset).Select(q =>
                new Query(start + q.StartOffset, start + q.StartOffset + q.FragmentLength, q.StartOffset == 0, functions)));
        }
        return (queries, unread);
    }

    // The queries of a statement, in its blocks and body too, and its built-in functions
    class Found : TSqlFragmentVisitor
    {
        public readonly List<TSqlStatement> Queries = new();
        public readonly List<int> Functions = new();

        public override void Visit(SelectStatement node) => Queries.Add(node);
        public override void Visit(InsertStatement node) => Queries.Add(node);
        public override void Visit(UpdateStatement node) => Queries.Add(node);
        public override void Visit(DeleteStatement node) => Queries.Add(node);

        // Only a built-in is called without its schema. A method (x.value()) is case-sensitive
        public override void Visit(FunctionCall node)
        {
            if (node.CallTarget == null && node.FunctionName.QuoteType == QuoteType.NotQuoted) Functions.Add(node.StartOffset);
        }
        public override void Visit(CastCall node) => Functions.Add(node.StartOffset);
        public override void Visit(TryCastCall node) => Functions.Add(node.StartOffset);
        public override void Visit(TryConvertCall node) => Functions.Add(node.StartOffset);
        public override void Visit(ParseCall node) => Functions.Add(node.StartOffset);
        public override void Visit(TryParseCall node) => Functions.Add(node.StartOffset);
        public override void Visit(IIfCall node) => Functions.Add(node.StartOffset);
    }
}
