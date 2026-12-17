ifeq ($(shell test -f App/Articles/ArticleEdition.swift && grep -q MODULE_ARTICLES App.xcodeproj/project.pbxproj && printf yes),yes)
.PHONY: articles
override export FROM := $(value FROM)
override export SITE := $(value SITE)

articles: .build/article-seed
	@.build/article-seed

.build/article-seed: scripts/ArticleSeed.swift App/Articles/ArticleEdition.swift App/Articles/ArticleMarkdown.swift
	@mkdir -p .build
	xcrun swiftc -swift-version 6 -D MODULE_ARTICLES $^ -o $@
endif
