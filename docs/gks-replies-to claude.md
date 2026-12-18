
1. The name of the spec project: Microapi? Or your better suggestion

2. The licences: current is MIT - stick with that unless you have good reason otherwise;

3. The adapter's language (Python or Julia): both?

4. Version numbering (I'd use 0.x). sounds fine.

5. Rules for runs with more than two scenarios: is every scenario compared with the first, are all pairs compared, or
does the client name the pairs? Perhaps both optionally "compare to first", or "compare cumulatively". He's an old
example of comparing cumulatively that works quite well:
https://ifs.org.uk/journals/ten-years-mrs-thatcher-distributional-consequences

6. Whether help text is inline Markdown or a link, or either: markdown, since you could always embed links in it. Or
does some other format work better with JSON?

7. ScotBen's pages: which sub-structs of TaxBenefitSystem become pages as they stand, and how lmt and nmt_bens are
split: This is a good question. lmt and nmt are themselves split into sub-structs, so ideally we should be able to
support a heirarchy of structs. My original draft of this (it's not in the current implementation, and may have existed
only in my head) had a set_page instruction which set the position in the heirarchy you were working from (only look at
lmt- subsystems, for instance). In general, I'd want to always keep the existing structs because it's a maintenance
nightmare otherwise, but other models could do whatever they want, I suppose. 