import json
import sqlite3

def classify_artifacts():
    # Load JSON data
    with open('cards.json', 'r', encoding='utf-8') as f:
        data = json.load(f)
    
    c_data = data.get('C', {})
    a_data = data.get('A', {})
    
    def determine_column(stats_str, name):
        stats = str(stats_str).strip()
        # 规则书判断逻辑：
        # 第三列神器通常具有 "生命:" 和 "充能:" 属性
        if "生命:" in stats or "充能:" in stats:
            return 3
        # 第一列神器通常具有 "速度:" 和 "意志:" 属性
        elif "速度:" in stats and "意志:" in stats:
            return 1
        # 第二列神器通常具有 "防御:"、"攻击:"、"冥想:" 骰点分布属性
        elif "防御:" in stats or "攻击:" in stats or "冥想:" in stats:
            return 2
        else:
            print(f"Warning: Could not classify '{name}' with stats '{stats}', defaulting to 1")
            return 1

    # Connect to database
    conn = sqlite3.connect('dust_cards.db')
    cursor = conn.cursor()
    
    # Add column column to both tables if not exists
    try:
        cursor.execute("ALTER TABLE artifacts ADD COLUMN artifact_column INTEGER")
        cursor.execute("ALTER TABLE another_artifacts ADD COLUMN artifact_column INTEGER")
    except sqlite3.OperationalError:
        pass # Column already exists
    
    # Process Artifacts (C)
    for k, v in c_data.items():
        col = determine_column(v.get('CData', ''), v.get('Cname', ''))
        cursor.execute("UPDATE artifacts SET artifact_column = ? WHERE id = ?", (col, k))
        # Update JSON object as well
        data['C'][k]['column'] = col
        
    # Process Another Artifacts (A)
    for k, v in a_data.items():
        col = determine_column(v.get('AData', ''), v.get('Aname', ''))
        cursor.execute("UPDATE another_artifacts SET artifact_column = ? WHERE id = ?", (col, k))
        # Update JSON object as well
        data['A'][k]['column'] = col
        
    conn.commit()
    conn.close()
    
    # Save back to JSON
    with open('cards.json', 'w', encoding='utf-8') as f:
        json.dump(data, f, ensure_ascii=False, indent=4)
        
    print("Classification complete!")
    print("\n--- Artifacts (C) Summary ---")
    c_col1 = [v['Cname'] for v in data['C'].values() if v['column'] == 1]
    c_col2 = [v['Cname'] for v in data['C'].values() if v['column'] == 2]
    c_col3 = [v['Cname'] for v in data['C'].values() if v['column'] == 3]
    print(f"Column 1 ({len(c_col1)}): {', '.join(c_col1[:5])}...")
    print(f"Column 2 ({len(c_col2)}): {', '.join(c_col2[:5])}...")
    print(f"Column 3 ({len(c_col3)}): {', '.join(c_col3[:5])}...")

if __name__ == "__main__":
    classify_artifacts()
