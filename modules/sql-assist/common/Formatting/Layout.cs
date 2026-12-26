// How a query is laid out:
//
//   SELECT                                   Each clause starts a line.
//     o.Id,                                  A list of one element stays on its clause's line, and
//     c.Name AS "Customer"                   one of several has each on a line of its own, indented.
//   FROM Orders o
//   INNER JOIN Customers c
//     ON c.Id = o.CustomerId                 A join's condition goes on the next line.
//       AND c.Active = 1
//   WHERE o.Total > 0
//     AND o.Id IN (                          Each AND and OR starts a line, but those in parentheses
//       SELECT OrderId                       that fit on it. A subquery is indented in its own.
//       FROM Payments
//     )
//   GROUP BY o.Id
//
// What is in parentheses, and a CASE, stays on its line while it fits in Width; else each of its
// elements, conditions or WHENs gets one. It reads words and parentheses, not the whole grammar, so
// what it doesn't know stays on the line of its clause.
using System.Text;

namespace SqlAssist;

public sealed class Layout
{
    const int Width = 100;

    static HashSet<string> Set(string words) => words.Split(' ', StringSplitOptions.RemoveEmptyEntries).ToHashSet();

    // What starts a query in parentheses
    static readonly HashSet<string> Starts = Set("select with insert update delete values");
    // Words with a space between them and a '('; a function has none
    static readonly HashSet<string> Spaced = Set(@"in values and or not on as over top exists any all some when then else case
        select distinct from join apply where having by with using set union except intersect like between is option into
        group filter output returning lateral materialized escape conflict limit offset fetch update pivot unpivot sets"
        .ReplaceLineEndings(" "));
    // Keywords that are a value, so an operator after one has two sides
    static readonly HashSet<string> Values = Set("null true false end default current_timestamp current_date current_user user");

    // T-SQL's table hints and OPTION (RECOMPILE)
    static readonly HashSet<string> Hints = Set(@"forceseek forcescan holdlock nolock nowait paglock readcommitted readcommittedlock
        readpast readuncommitted repeatableread rowlock serializable snapshot tablock tablockx updlock xlock recompile"
        .ReplaceLineEndings(" "));

    readonly string source;
    readonly List<SqlToken> tokens;
    readonly string[] lower;
    readonly HashSet<int> upper;
    readonly bool tsql;
    readonly string unit, margin, newLine;
    // The index of the ')' or ']' closing each '(' or '[' (-1 for none)
    readonly int[] closing;
    // The comments written before each token, on their own lines, and after it, on its line
    readonly List<Comment>[] leading, trailing;
    // The '(' that have a space before besides those after Spaced
    readonly HashSet<int> spacedParens = new();

    // What is being written
    sealed class Output
    {
        public readonly StringBuilder Text = new();
        public int Column;
        // How deep the line is, and one that goes on from it
        public int Indent, Continued = 1;
        // The line break before the next token: its depth, and whether a clause starts there
        public int? Break;
        public bool Clause;
        // A -- comment was written: nothing else fits on the line
        public bool Closed;
        // Flat: all on one line. Failed: it couldn't be
        public bool Flat, Failed;
    }
    Output output = new();

    public Layout(string source, List<SqlToken> tokens, HashSet<int>? upper, bool tsql, string unit, string margin, string newLine)
    {
        (this.source, this.tokens, this.tsql, this.unit, this.margin, this.newLine) = (source, tokens, tsql, unit, margin, newLine);
        this.upper = upper ?? new();
        lower = tokens.Select(t => t.Kind == SqlKind.Word || t.Kind == SqlKind.Symbol ? t.Text.ToLowerInvariant() : "").ToArray();
        for (int i = 1; i < tokens.Count; i++)
        {
            // o.Date, and a Postgres name after AS: names whatever they are
            if (tokens[i].Kind == SqlKind.Word && (lower[i - 1] == "." || i + 1 < tokens.Count && lower[i + 1] == "."
                || !tsql && lower[i - 1] == "as" && lower[i] is not ("materialized" or "not") && !Starts.Contains(lower[i])))
                lower[i] = "";
        }

        closing = Enumerable.Repeat(-1, tokens.Count).ToArray();
        var open = new Stack<int>();
        for (int i = 0; i < tokens.Count; i++)
        {
            if (lower[i] is "(" or "[") open.Push(i);
            else if (lower[i] is ")" or "]" && open.Count > 0) closing[open.Pop()] = i;
        }

        leading = tokens.Select(_ => new List<Comment>()).ToArray();
        trailing = tokens.Select(_ => new List<Comment>()).ToArray();
        for (int i = 1; i < tokens.Count; i++)
        {
            foreach (var comment in Comment.Between(source, tokens[i - 1].End, tokens[i].Start))
                (comment.OwnLine || leading[i].Count > 0 ? leading[i] : trailing[i - 1]).Add(comment);
        }
        // Those around a comma go after it: a -- the first⏎, b
        for (int i = 1; i < tokens.Count; i++)
        {
            if (lower[i] is not ("," or ";")) continue;
            trailing[i].InsertRange(0, trailing[i - 1]);
            trailing[i - 1].Clear();
            if (lower[i] == ";" || i + 1 == tokens.Count) continue;
            leading[i + 1].InsertRange(0, leading[i]);
            leading[i].Clear();
        }
    }

    public string Write()
    {
        output.Column = margin.Length;
        Block(0, tokens.Count, 0);
        return output.Text.ToString();
    }

    // ---- Clauses ----

    enum Shape { Plain, List, Condition, Join, With }

    // A clause: how many tokens its keywords are, and how the rest is laid out
    readonly record struct Clause(string Name, int Head, Shape Shape);

    // What the clauses before tell of the one at a token
    sealed class Reading
    {
        // select, insert, update, delete: what the statement is
        public string? Kind;
        public string Clause = "";
        public bool Set, Body, Joined;
    }

    // The clause starting at i in the query from..to, or null when none does
    Clause? ClauseAt(int i, int from, int to, Reading reading)
    {
        string At(int k) => k >= from && k < to ? lower[k] : "";
        var (word, next, previous) = (lower[i], At(i + 1), At(i - 1));
        // For the words that are also names in T-SQL: whether one is where a name can't be
        bool standsAlone = i > from && previous is not ("," or "(" or "." or "as" or "by" or "select") && !IsOperator(i - 1)
            && i + 1 < to && next is not ("," or ")" or ";" or ".") && !IsOperator(i + 1);
        switch (word)
        {
            case "with": return i == from && next != "(" ? new("with", 1, Shape.With) : null;
            case "select": return new("select", SelectHead(i, to), Shape.List);
            case "insert": return reading.Kind == null ? new("insert", next == "into" ? 2 : 1, Shape.Plain) : null;
            case "update": return reading.Kind == null ? new("update", 1, Shape.Plain) : null;
            case "delete":
                if (reading.Kind != null) return null;
                int head = 1;
                if (next == "top" && At(i + 2) == "(" && closing[i + 2] > 0) head = closing[i + 2] - i + 1;
                return new("delete", At(i + head) == "from" ? head + 1 : head, Shape.Plain);
            case "set": return reading.Kind == "update" && !reading.Set || previous == "update" ? new("set", 1, Shape.List) : null;
            case "output":
                return tsql && reading.Kind is "insert" or "update" or "delete" && !reading.Body && standsAlone ? new("output", 1, Shape.List) : null;
            case "into": return reading.Kind == "select" ? new("into", 1, Shape.Plain) : null;
            case "from": return previous != "distinct" ? new("from", 1, Shape.List) : null;
            case "using": return !tsql && reading.Kind == "delete" && !reading.Joined ? new("using", 1, Shape.List) : null;
            case "where" or "having": return new(word, 1, Shape.Condition);
            case "group" or "order": return next == "by" ? new(word, 2, Shape.List) : null;
            case "union" or "intersect" or "except": return new(word, next is "all" or "distinct" ? 2 : 1, Shape.Plain);
            case "values":
                return i == from || reading.Kind == "insert" && previous != "default" && !reading.Body ? new("values", 1, Shape.List) : null;
            case "exec" or "execute": return tsql && reading.Kind == "insert" && !reading.Body ? new("exec", 1, Shape.Plain) : null;
            case "limit": return !tsql ? new("limit", 1, Shape.Plain) : null;
            case "offset": return !tsql || reading.Clause == "order" && standsAlone ? new("offset", 1, Shape.Plain) : null;
            case "fetch": return reading.Clause != "offset" ? new("fetch", 1, Shape.Plain) : null;
            case "returning": return !tsql ? new("returning", 1, Shape.List) : null;
            case "window": return At(i + 2) == "as" && At(i + 3) == "(" ? new("window", 1, Shape.List) : null;
            case "for": return next is "update" or "share" or "no" or "key" or "xml" or "json" or "browse" ? new("for", 1, Shape.Plain) : null;
            case "option": return tsql && next == "(" ? new("option", 1, Shape.Plain) : null;
            case "on": return !tsql && next == "conflict" ? new("conflict", 2, Shape.Plain) : null;
        }

        // [INNER | LEFT | RIGHT | FULL | CROSS | NATURAL] [OUTER] [hint] JOIN, CROSS | OUTER APPLY
        if (word is not ("join" or "inner" or "left" or "right" or "full" or "cross" or "outer" or "natural")) return null;
        for (int k = i; k < Math.Min(i + 4, to); k++)
        {
            if (lower[k] == "join" || lower[k] == "apply" && k > i) return new("join", k - i + 1, Shape.Join);
            if (lower[k] is not ("inner" or "left" or "right" or "full" or "cross" or "outer" or "natural" or "loop" or "hash" or "merge" or "remote")) break;
        }
        return null;
    }

    // SELECT and what goes on its line before the list: ALL, DISTINCT [ON (...)], TOP (10) PERCENT WITH TIES
    int SelectHead(int i, int to)
    {
        int k = i + 1;
        bool Is(string word) => k < to && lower[k] == word;
        if (Is("all") || Is("distinct"))
        {
            k++;
            if (!tsql && Is("on") && k + 1 < to && closing[k + 1] > 0) k = closing[k + 1] + 1;
        }
        if (tsql && Is("top") && k + 1 < to)
        {
            k = (closing[k + 1] > 0 ? closing[k + 1] : k + 1) + 1;
            if (Is("percent")) k++;
            if (Is("with") && k + 1 < to && lower[k + 1] == "ties") k += 2;
        }
        return k - i;
    }

    // The query from..to, its clauses at indent
    void Block(int from, int to, int indent)
    {
        var reading = new Reading();
        int i = from;
        while (i < to)
        {
            var clause = ClauseAt(i, from, to, reading) ?? new Clause("", 0, Shape.Plain);
            int head = Math.Min(i + clause.Head, to);
            if (clause.Name is "select" or "insert" or "update" or "delete") reading.Kind ??= clause.Name;
            if (clause.Name is "from" or "where" or "values" or "select" or "exec") reading.Body = true;
            reading.Set |= clause.Name == "set";
            reading.Joined |= clause.Name == "join";
            reading.Clause = clause.Name;

            int end = head;
            while (end < to && (end == i || ClauseAt(end, from, to, reading) == null) && lower[end] != ";")
                end = Next(end, to);
            if (end == i) end = head = i + 1;

            for (int k = i; k < head; k = Next(k, head)) if (tokens[k].Kind == SqlKind.Word) upper.Add(tokens[k].Start);
            if (clause.Name == "offset")
                for (int k = head; k < end; k++) if (lower[k] is "row" or "rows" or "next" or "first" or "only") upper.Add(tokens[k].Start);
            SpaceNames(clause, head, end);

            if (i > from && lower[i] != ";") (output.Break, output.Clause) = (indent, true);
            Inline(i, head);
            switch (clause.Shape)
            {
                case Shape.List or Shape.With: List(head, end, indent + 1); break;
                case Shape.Condition: Condition(head, end, indent + 1); break;
                case Shape.Join: Join(head, end, indent + 1); break;
                default: Inline(head, end); break;
            }
            i = end;
        }
    }

    // The parentheses that follow a name and aren't a function's: INSERT INTO t (a, b), WITH c (a, b)
    // AS. In a FROM they may be either, so they are left as written
    void SpaceNames(Clause clause, int from, int to)
    {
        for (int k = from; k < to; k = Next(k, to))
        {
            if (lower[k] != "(" || k == 0) continue;
            if (clause.Name is "insert" or "with" || clause.Name is "from" or "join" && tokens[k - 1].End < tokens[k].Start) spacedParens.Add(k);
        }
    }

    void List(int from, int to, int indent)
    {
        var commas = Commas(from, to);
        int start = from;
        foreach (int end in commas.Append(to))
        {
            if (commas.Count > 0) output.Break = indent;
            Inline(start, Math.Min(end + 1, to));
            start = end + 1;
        }
    }

    void Condition(int from, int to, int indent)
    {
        int start = from;
        var connectives = Connectives(from, to);
        // A subquery in the first one is indented as in those below it
        if (connectives.Count > 0 && output.Break == null) output.Indent = indent;
        foreach (int connective in connectives.Append(to))
        {
            Inline(start, connective);
            if (connective < to) output.Break = indent;
            start = connective;
        }
    }

    // The table, then each ON (several for nested joins) on a line of its own
    void Join(int from, int to, int indent)
    {
        int start = from;
        bool condition = false;
        for (int k = from; k <= to; k = k < to ? Next(k, to) : k + 1)
        {
            if (k < to && lower[k] != "on") continue;
            if (condition) Condition(start, k, indent + 1);
            else Inline(start, k);
            if (k < to) output.Break = indent;
            (start, condition) = (k, true);
        }
    }

    // ---- Expressions ----

    void Inline(int from, int to)
    {
        int i = from;
        while (i < to)
        {
            if (lower[i] == "(" && closing[i] > 0 && closing[i] < to) { Group(i); i = closing[i] + 1; }
            else if (lower[i] == "case" && CaseEnd(i, to) is var end && end > 0) { Case(i, end); i = end + 1; }
            else Emit(i++);
        }
    }

    void Group(int open)
    {
        int close = closing[open], from = open + 1;
        bool query = from < close && Starts.Contains(lower[from]) && !(lower[from] == "with" && lower[from + 1] == "(");
        Emit(open);
        int indent = output.Indent;
        if (query)
        {
            if (output.Flat) { output.Failed = true; return; }
            output.Break = indent + 1;
            Block(from, close, indent + 1);
            output.Break = indent;
            Emit(close);
            return;
        }
        if (Flat(from, close + 1)) return;

        var commas = Commas(from, close);
        bool comments = Enumerable.Range(open, close - open + 1).Any(k => leading[k].Count > 0 && k > open || trailing[k].Any(c => c.Line) && k < close);
        bool subquery = Enumerable.Range(from, close - from).Any(k => lower[k] == "(" && k + 1 < close && Starts.Contains(lower[k + 1]));
        bool window = lower[from] is "partition" or "order";
        if (Connectives(from, close).Count > 0 && commas.Count == 0)
        {
            output.Break = indent + 1;
            Condition(from, close, indent + 1);
        }
        else if (commas.Count > 0 && !window && (comments || !subquery)) List(from, close, indent + 1);
        else
        {
            Inline(from, close + 1);
            return;
        }
        output.Break = indent;
        Emit(close);
    }

    void Case(int from, int end)
    {
        if (Flat(from, end + 1)) return;
        Emit(from);
        int indent = output.Indent, start = from + 1;
        for (int k = start; k <= end; k = k < end && lower[k] == "case" && CaseEnd(k, end) is var inner && inner > 0 ? inner + 1 : Next(k, end + 1))
        {
            if (k < end && lower[k] is not ("when" or "else")) continue;
            Inline(start, k);
            output.Break = k < end ? indent + 1 : indent;
            start = k;
        }
        Emit(end);
    }

    // Writes from..to on the line when it fits in it, and returns whether it did
    bool Flat(int from, int to)
    {
        if (output.Flat)
        {
            for (int i = from; i < to; i++)
            {
                if (lower[i] == "(" && closing[i] > 0) { Group(i); i = closing[i]; }
                else Emit(i);
            }
            return true;
        }
        if (output.Closed || output.Break != null) return Attempt(from, to, (output.Break ?? output.Continued) * unit.Length + margin.Length);
        return Attempt(from, to, output.Column);
    }

    bool Attempt(int from, int to, int column)
    {
        // Written apart first
        var real = output;
        output = new Output { Flat = true };
        Flat(from, to);
        var attempt = output;
        output = real;
        if (attempt.Failed || column + attempt.Column > Width) return false;
        output.Flat = true;
        Flat(from, to);
        output.Flat = false;
        return true;
    }

    // The token after i at its depth: after its ')' for a '('
    int Next(int i, int to) => closing[i] > 0 && closing[i] < to ? closing[i] + 1 : i + 1;

    int CaseEnd(int from, int to)
    {
        int depth = 0;
        for (int k = from; k < to; k = Next(k, to))
        {
            if (lower[k] == "case") depth++;
            else if (lower[k] == "end" && --depth == 0) return k;
        }
        return -1;
    }

    List<int> Commas(int from, int to)
    {
        var found = new List<int>();
        for (int k = from; k < to; k = Next(k, to)) if (lower[k] == ",") found.Add(k);
        return found;
    }

    // The ANDs and ORs of a condition, but a BETWEEN's and those in a CASE
    List<int> Connectives(int from, int to)
    {
        var found = new List<int>();
        bool between = false;
        for (int k = from; k < to; k = Next(k, to))
        {
            if (lower[k] == "case" && CaseEnd(k, to) is var end && end > 0) k = end;
            else if (lower[k] == "between") between = true;
            else if (lower[k] == "and" && between) between = false;
            else if (lower[k] is "and" or "or") found.Add(k);
        }
        return found;
    }

    // ---- Tokens ----

    void Emit(int i)
    {
        if (leading[i].Count > 0)
        {
            if (output.Flat) output.Failed = true;
            int indent = output.Break ?? output.Continued;
            bool goesOn = output.Break == null;
            // Before a clause, the ones written deeper than it are about the clause above
            int column = Column(tokens[i].Start);
            foreach (var comment in leading[i])
            {
                NewLine(output.Clause && Column(comment.Start) > column ? indent + 1 : indent, goesOn);
                Append(comment.Text);
            }
            NewLine(indent, goesOn);
        }
        else if (output.Break is { } indent) NewLine(indent, false);
        else if (output.Closed) NewLine(output.Continued, true);
        else if (output.Text.Length > 0 && Space(i)) Append(" ");
        (output.Break, output.Clause, output.Closed) = (null, false, false);

        Append(IsUpper(i) ? tokens[i].Text.ToUpperInvariant() : tokens[i].Text);
        foreach (var comment in trailing[i])
        {
            Append(" " + comment.Text);
            if (!comment.Line) continue;
            output.Closed = true;
            if (output.Flat) output.Failed = true;
        }
    }

    int Column(int offset) => offset - (offset == 0 ? 0 : source.LastIndexOf('\n', offset - 1) + 1);

    void NewLine(int indent, bool goesOn)
    {
        output.Text.Append(newLine).Append(margin).Append(string.Concat(Enumerable.Repeat(unit, indent)));
        output.Column = margin.Length + indent * unit.Length;
        output.Indent = indent;
        if (!goesOn) output.Continued = indent + 1;
    }

    void Append(string text)
    {
        output.Text.Append(text);
        int line = text.LastIndexOf('\n');
        output.Column = line < 0 ? output.Column + text.Length : text.Length - line - 1;
    }

    bool IsUpper(int i)
    {
        if (tokens[i].Kind != SqlKind.Word || lower[i] == "") return false;
        if (tokens[i].Keyword || upper.Contains(tokens[i].Start)) return true;
        // Keywords only where they are, names elsewhere
        var (previous, next) = (i > 0 ? lower[i - 1] : "", i + 1 < tokens.Count ? lower[i + 1] : "");
        return lower[i] switch
        {
            "over" => next == "(",
            "partition" => next == "by",
            "within" => next == "group",
            "ties" => previous == "with",
            "rows" or "range" => next is "between" or "unbounded" or "current",
            "unbounded" => next is "preceding" or "following",
            "preceding" or "following" => previous == "unbounded" || i > 0 && tokens[i - 1].Kind == SqlKind.Value,
            "row" => previous == "current",
            "recursive" => previous == "with",
            "nulls" => next is "first" or "last",
            "first" or "last" => previous == "nulls",
            "skip" => next == "locked",
            "locked" => previous == "skip",
            "at" => next == "time",
            "time" => previous == "at" && next == "zone",
            "zone" => previous == "time",
            "xml" or "json" => tsql && previous == "for",
            "path" or "auto" or "raw" or "explicit" => tsql && previous is "xml" or "json",
            _ when tsql && Hints.Contains(lower[i]) => previous is "(" or "," && next is ")" or ",",
            _ => false,
        };
    }

    bool IsOperator(int i) => i >= 0 && tokens[i].Kind == SqlKind.Symbol && lower[i] is not (")" or "]" or "(" or "[" or "," or ";" or ".");

    bool Touches(int i) => tokens[i - 1].End == tokens[i].Start;

    // Whether the operator at i has nothing at its left: -1, @name
    bool IsPrefix(int i)
    {
        if (!IsOperator(i)) return false;
        if (i == 0) return true;
        return tokens[i - 1].Kind switch
        {
            SqlKind.Symbol => lower[i - 1] is not (")" or "]" or "."),
            SqlKind.Word => tokens[i - 1].Keyword && lower[i - 1] != "" && !Values.Contains(lower[i - 1]),
            _ => false,
        };
    }

    // Whether there is a space before the token at i
    bool Space(int i)
    {
        if (i == 0) return false;
        var (previous, word) = (lower[i - 1], lower[i]);
        if (word is "," or ";" or ")" or "]" or "." or "::" || previous is "(" or "[" or "." or "::") return false;
        if (word == ":" || previous == ":") return !Touches(i);
        if (IsPrefix(i - 1) && Touches(i)) return false;
        if (word == "[") return previous == ",";
        if (word == "(" && tokens[i - 1].Kind is SqlKind.Word or SqlKind.Quoted) return Spaced.Contains(previous) || spacedParens.Contains(i);
        return true;
    }
}
