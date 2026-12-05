use Test;
plan 2;
like "line1\nline2", /line3/, 'multiline fail';
unlike "line1\nline2", /line2/, 'multiline unlike fail';
