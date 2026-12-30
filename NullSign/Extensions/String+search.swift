//
//  String+search.swift
//  NullSign
//

extension String {
	func matches(search query: String) -> Bool {
		query.isEmpty || localizedCaseInsensitiveContains(query)
	}
}
