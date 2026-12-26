// textDocument/formatting and rangeFormatting: lays out the queries of a document (SELECT, INSERT,
// UPDATE, DELETE, wherever they are: a script, a procedure's body, a view) as Layout.cs says, and
// leaves everything else as written. Each dialect's subclass says where they are and reads their
// tokens.
//
// Only spaces, line breaks and the case of keywords may change: each query laid out is read again,
// and left as it was when its tokens or its comments are not the same ones.
namespace SqlAssist;

public enum SqlKind
{
    // A bare word: a keyword or a name
    Word,
    // A name in quotes or brackets
    Quoted,
    // A string, a number, a variable, a parameter
    Value,
    // An operator (whole: >=, ::), or one of ( ) [ ] , ; .
    Symbol,
}

// A token other than spaces and comments. Keyword: a word written in upper case
public sealed record SqlToken(int Start, int End, string Text, SqlKind Kind, bool Keyword = false);

// A query to lay out. Top: not inside another statement, so it starts at the start of its line.
// Upper: where more words to write in upper case start (the built-in functions)
public sealed record Query(int Start, int End, bool Top, HashSet<int>? Upper = null);

public abstract class Formatter
{
    // Whether the dialect is T-SQL, for the words that are clauses in one dialect and names in the other
    protected abstract bool TSql { get; }

    protected abstract List<SqlToken> Tokens(string text);

    // The queries, in order and apart, and how many statements couldn't be read
    protected abstract (List<Query> Queries, int Unread) Queries(string text, List<SqlToken> tokens);

    // The edits, one per query that changes, of the queries touching from..to, and how many
    // statements were left as written because they couldn't be read
    public (List<TextEdit> Edits, int Unread) Format(Document document, FormattingOptions options, int from, int to)
    {
        var text = document.Text;
        var tokens = Tokens(text);
        var (queries, unread) = Queries(text, tokens);
        var unit = options.InsertSpaces ? new string(' ', Math.Max(options.TabSize, 1)) : "\t";
        var newLine = text.Contains("\r\n") ? "\r\n" : "\n";
        var edits = new List<TextEdit>();
        // The query before: where it ended, and what its lines start with
        int previousEnd = -1;
        string previousMargin = "";

        for (int q = 0; q < queries.Count; q++)
        {
            var query = queries[q];
            int first = FirstFrom(tokens, query.Start), last = FirstFrom(tokens, query.End) - 1;
            // Its ';' goes with it when it is on its last line. On a line of its own it stays there,
            // as the one of ";WITH"
            while (last > first && tokens[last].Text == ";") last--;
            if (last < first) continue;
            if (last + 1 < tokens.Count && tokens[last + 1].Text == ";" && !HasNewLine(text, tokens[last].End, tokens[last + 1].Start)) last++;

            int start = tokens[first].Start, end = tokens[last].End;
            int lineStart = start == 0 ? 0 : text.LastIndexOf('\n', start - 1) + 1;
            var indentation = Indentation(text, lineStart);
            var before = first > 0 && tokens[first - 1].End > lineStart ? tokens[first - 1] : null;
            string margin, lead = "";
            int editStart = start;
            if (before == null)
            {
                bool alone = lineStart + indentation.Length == start;
                margin = query.Top && alone ? "" : indentation;
                if (alone) (editStart, lead) = (lineStart, margin);
            }
            else if (before.Text == ";" && lineStart + indentation.Length == before.Start && previousEnd <= lineStart)
            {
                // ;WITH
                margin = indentation;
            }
            else
            {
                // After something else on its line: on one of its own, deeper after an IF or a BEGIN
                margin = previousEnd > lineStart ? previousMargin
                    : before.Text == ";" || before.Text.ToLowerInvariant() is "as" or "for" || query.Top || !TSql ? indentation
                    : indentation + unit;
                lead = newLine + margin;
                editStart = start;
                while (editStart > before.End && text[editStart - 1] is ' ' or '\t') editStart--;
            }

            // What follows on its last line (END, ELSE...), unless it is a query, which moves itself
            string tail = "";
            int editEnd = end;
            if (last + 1 < tokens.Count && tokens[last + 1] is { } after && !HasNewLine(text, end, after.Start)
                && string.IsNullOrWhiteSpace(text[end..after.Start]) && after.Text != ";"
                && !(q + 1 < queries.Count && queries[q + 1].Start == after.Start))
            {
                tail = newLine + indentation;
                editEnd = after.Start;
            }

            if (end >= from && start <= to)
            {
                var own = tokens.GetRange(first, last - first + 1);
                var laid = new Layout(text, own, query.Upper, TSql, unit, margin, newLine).Write();
                if (!Same(text[start..end], laid))
                {
                    // A bug of Layout's: said apart in the client's log, without the query
                    Console.Error.WriteLine($"format: the query at line {document.Position(start).Line + 1} wouldn't keep its tokens");
                    unread++;
                }
                else
                {
                    var written = lead + laid + tail;
                    if (written != text[editStart..editEnd]) edits.Add(new TextEdit(document.Range(editStart, editEnd), written));
                }
            }
            (previousEnd, previousMargin) = (end, margin);
        }
        return (edits, unread);
    }

    // The index of the first token starting at offset or after it
    static int FirstFrom(List<SqlToken> tokens, int offset)
    {
        int low = 0, high = tokens.Count;
        while (low < high)
        {
            int middle = (low + high) / 2;
            if (tokens[middle].Start < offset) low = middle + 1;
            else high = middle;
        }
        return low;
    }

    static bool HasNewLine(string text, int from, int to) => text.IndexOf('\n', from, to - from) >= 0;

    static string Indentation(string text, int lineStart)
    {
        int end = lineStart;
        while (end < text.Length && text[end] is ' ' or '\t') end++;
        return text[lineStart..end];
    }

    // Whether two texts have the same tokens, but for the case of words, and the same comments
    // (which may go to the other side of a comma)
    bool Same(string before, string after)
    {
        var a = Tokens(before);
        var b = Tokens(after);
        return a.Count == b.Count
            && a.Zip(b).All(p => p.First.Kind == p.Second.Kind && string.Equals(p.First.Text, p.Second.Text,
                p.First.Kind == SqlKind.Word ? StringComparison.OrdinalIgnoreCase : StringComparison.Ordinal))
            && Comments(before, a).SequenceEqual(Comments(after, b));
    }

    static IEnumerable<string> Comments(string text, List<SqlToken> tokens)
    {
        var found = new List<string>();
        for (int i = 0; i <= tokens.Count; i++)
            found.AddRange(Comment.Between(text, i == 0 ? 0 : tokens[i - 1].End, i == tokens.Count ? text.Length : tokens[i].Start).Select(c => c.Text));
        return found.Order(StringComparer.Ordinal);
    }
}

// A comment. OwnLine: nothing before it on its line. Line: a -- one, which ends its line
public sealed record Comment(int Start, string Text, bool OwnLine, bool Line)
{
    // The comments between two tokens, where there is nothing else but spaces
    public static List<Comment> Between(string text, int from, int to)
    {
        var found = new List<Comment>();
        bool ownLine = false;
        int i = from;
        while (i < to)
        {
            int start = i;
            if (text[i] == '\n') ownLine = true;
            if (char.IsWhiteSpace(text[i])) { i++; continue; }
            bool line = text[i] == '-';
            if (line)
            {
                i = text.IndexOf('\n', i, to - i);
                if (i < 0) i = to;
            }
            else
            {
                // Nested in both dialects
                int depth = 0;
                do
                {
                    if (string.CompareOrdinal(text, i, "/*", 0, 2) == 0) { depth++; i += 2; }
                    else if (string.CompareOrdinal(text, i, "*/", 0, 2) == 0) { depth--; i += 2; }
                    else i++;
                } while (depth > 0 && i < to);
                i = Math.Min(i, to);
            }
            found.Add(new Comment(start, text[start..i].TrimEnd(), ownLine, line));
            ownLine = false;
        }
        return found;
    }
}
