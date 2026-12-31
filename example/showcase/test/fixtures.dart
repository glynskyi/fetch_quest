// The entire TitleDetails selection is unconditional. Nullable fields are
// present in a GraphQL response even if the server has no value for them.
Map<String, Object?> mediaDefaults() => {
  for (final name in const [
    'title',
    'coverImage',
    'bannerImage',
    'genres',
    'startDate',
    'format',
    'episodes',
    'chapters',
    'score',
    'popularity',
    'synopsis',
    'siteUrl',
    'stats',
  ])
    name: null,
};
