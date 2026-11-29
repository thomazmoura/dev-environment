// The errors Postgres finds in a document's statements (../../common/Features.cs' IDiagnostics):
// names it doesn't know, a table's name where the FROM gave it an alias, a column of the
// wrong table... Each query (SELECT, WITH, INSERT, UPDATE, DELETE, MERGE, VALUES, TABLE) is
// described by the server as Expand * describes its probe: parsed and planned, never run, in a
// read-only transaction never committed. Postgres stops at a statement's first error, so each
// statement shows one at most.
//
// postgres_lsp reports the syntax errors itself, from its own parser. A statement reading a
// table that an earlier statement of the document creates is flagged, as the table isn't
// there until it runs.
using Npgsql;
using SqlAssist.Postgres.Pg;

namespace SqlAssist.Postgres.Diagnostics;

public sealed class Diagnostics : IDiagnostics
{
    const string Source = "postgres-assist";

    // The statements whose names the server resolves when describing them. The others (DDL...)
    // are only resolved when they run
    static readonly HashSet<string> Queries = new(StringComparer.OrdinalIgnoreCase)
    {
        "select", "with", "insert", "update", "delete", "merge", "values", "table",
    };

    // syntax_error is postgres_lsp's to report (and psql's :variables are one to the server),
    // undefined_parameter is a $1 that only the application fills in
    static readonly HashSet<string> Ignored = new() { "42601", "42P02" };

    public async Task<Diagnostic[]> Check(Document document, string connectionString, CancellationToken cancellation)
    {
        var text = document.Text;
        var statements = Parsing.Statements(text).Where(s => Queries.Contains(s[0].Text)).ToList();
        if (statements.Count == 0) return Array.Empty<Diagnostic>();

        var found = new List<Diagnostic>();
        await using var connection = new NpgsqlConnection(connectionString);
        await connection.OpenAsync(cancellation);
        foreach (var statement in statements)
        {
            int start = statement[0].Start;
            try
            {
                await PostgresConnections.Describe(connection, text[start..statement[^1].End], cancellation);
            }
            catch (PostgresException e)
            {
                if (Ignored.Contains(e.SqlState)) continue;
                var (from, to) = Where(text, statement, e.Position);
                var message = e.Hint is { Length: > 0 } hint ? e.MessageText + "\n" + hint : e.MessageText;
                found.Add(new Diagnostic(document.Range(from, to), DiagnosticSeverity.Error, message, Source, e.SqlState));
            }
        }
        return found.ToArray();
    }

    // The name the error's position (1-based, in characters from the statement's start) falls
    // in, with the parts after it (q.nope, not q), or the statement's first token when it has none
    static (int From, int To) Where(string text, List<Token> statement, int position)
    {
        if (position <= 0) return (statement[0].Start, statement[0].End);
        int offset = statement[0].Start;
        // Characters to UTF-16 indices: one beyond the BMP takes two
        for (int c = 1; c < position && offset < text.Length; c++)
            offset += char.IsHighSurrogate(text[offset]) && offset + 1 < text.Length ? 2 : 1;
        int i = statement.FindIndex(t => offset >= t.Start && offset < t.End);
        if (i >= 0)
        {
            int last = i;
            while (statement[last].IsName && last + 2 < statement.Count && statement[last + 1].IsSymbol('.')
                && statement[last + 1].Start == statement[last].End && statement[last + 2].Start == statement[last + 1].End
                && (statement[last + 2].IsName || statement[last + 2].IsSymbol('*')))
                last += 2;
            return (statement[i].Start, statement[last].End);
        }
        return (offset, Math.Min(offset + 1, text.Length));
    }
}
