// What the formatter (../../common/Formatting) needs of Postgres, from Parsing.cs's tokens and
// statements: the queries are the statements that start as one, the one an EXPLAIN explains, and
// the one of a CREATE VIEW or TABLE ... AS. A $$ body is a string, left as written.
namespace SqlAssist.Postgres.Pg;

public sealed class PgFormatter : Formatter
{
    // Postgres' reserved words (its documentation's appendix C) and those that are keywords wherever
    // they are in a query. Never one that can be a column's name
    static readonly HashSet<string> Keywords = new((@"all analyse analyze and any array as asc asymmetric between both
        by case cast collate column conflict constraint create cross current_date current_role current_time current_timestamp
        current_user default deferrable delete desc distinct do else end except exists false fetch filter for foreign from
        full grant group having ilike in initially inner insert intersect into is isnull join lateral leading left like limit
        localtime localtimestamp natural not notnull null offset on only or order outer overlaps placing primary references
        returning right select session_user set similar some symmetric table tablesample then to trailing true union unique
        update user using values variadic when where window with")
        .Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries), StringComparer.OrdinalIgnoreCase);
    static readonly string[] Starts = { "select", "insert", "update", "delete", "with", "values" };
    const string Operators = "+-*/<>=~!@#%^&|`?";

    protected override bool TSql => false;

    protected override List<SqlToken> Tokens(string text)
    {
        var tokens = new List<SqlToken>();
        foreach (var t in Parsing.Tokens(text))
        {
            var last = tokens.Count > 0 && tokens[^1].End == t.Start ? tokens[^1] : null;
            var before = tokens.Count > 1 && last != null && tokens[^2].End == last.Start ? tokens[^2] : null;
            var next = new SqlToken(t.Start, t.End, t.Text, t.Kind switch
            {
                Kind.Word => SqlKind.Word,
                Kind.Quoted => SqlKind.Quoted,
                Kind.Symbol => SqlKind.Symbol,
                _ => SqlKind.Value,
            }, t.Kind == Kind.Word && Keywords.Contains(t.Text));

            // Parts of one token: ::, :=, ->>, b'01', U&'\0061', .5, 1e-3
            void Join(int count)
            {
                int start = tokens[^count].Start;
                tokens.RemoveRange(tokens.Count - count, count);
                tokens.Add(next with { Start = start, Text = text[start..t.End], Keyword = false });
            }
            bool number = t.Kind == Kind.Number;
            if (last == null) tokens.Add(next);
            else if (last.Text == ":" && t.Text is ":" or "=" || last.Kind == SqlKind.Symbol && t.Kind == Kind.Symbol && IsOperator(text[last.Start..t.End])) Join(1);
            else if (t.Kind == Kind.String && last.Text.ToLowerInvariant() is "b" or "x" or "n") Join(1);
            else if (t.Kind is Kind.String or Kind.Quoted && last.Text == "&" && before?.Text is "u" or "U") Join(2);
            else if (number && last.Text == "." && !(before is { } b && (b.Kind != SqlKind.Symbol || b.Text is ")" or "]"))) Join(1);
            else if (number && last.Text is "+" or "-" && before is { Kind: SqlKind.Value } mantissa && IsMantissa(mantissa.Text)) Join(2);
            else tokens.Add(next);
        }
        return tokens;
    }

    static bool IsMantissa(string text) =>
        (char.IsAsciiDigit(text[0]) || text[0] == '.') && text[^1] is 'e' or 'E' && !text.StartsWith("0x", StringComparison.OrdinalIgnoreCase);

    // Whether the characters are one operator: one ends in + or - only with one of the others in it (=-1 is two)
    static bool IsOperator(string text) => text.All(c => Operators.Contains(c))
        && (text[^1] is not ('+' or '-') || text.Any(c => "~!@#%^&|`?".Contains(c)));

    protected override (List<Query> Queries, int Unread) Queries(string text, List<SqlToken> _)
    {
        var queries = new List<Query>();
        int unread = 0;
        foreach (var statement in Parsing.Statements(Parsing.Tokens(text)))
        {
            int first = Start(statement);
            if (first < 0) continue;
            int depth = 0;
            bool balanced = true;
            foreach (var token in statement)
            {
                if (token.IsSymbol('(')) depth++;
                else if (token.IsSymbol(')') && --depth < 0) balanced = false;
            }
            if (!balanced || depth != 0) unread++;
            else queries.Add(new Query(statement[first].Start, statement[^1].End, first == 0));
        }
        return (queries, unread);
    }

    // The index of the token the statement's query starts at, -1 when it has none
    static int Start(List<Token> t)
    {
        bool StartsAt(int i) => i < t.Count && t[i].Kind == Kind.Word && Starts.Contains(t[i].Lower);
        int parens = t.TakeWhile(token => token.IsSymbol('(')).Count();
        if (StartsAt(parens)) return 0;
        bool create = t[0].Is("create") && t.Take(5).Any(token => token.Is("view") || token.Is("table"));
        if (!create && !t[0].Is("explain")) return -1;
        int depth = 0;
        for (int i = 1; i < t.Count; i++)
        {
            if (t[i].IsSymbol('(')) depth++;
            else if (t[i].IsSymbol(')')) depth--;
            else if (depth == 0 && StartsAt(i) && (!create || t[i - 1].Is("as"))) return i;
        }
        return -1;
    }
}
