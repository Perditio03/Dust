import urllib.request
import json
import sqlite3
import os
import time

BASE_URL = "http://www.dusttool.top/"
JSON_URL = BASE_URL + "card.JSON"
DB_PATH = "dust_cards.db"
IMG_DIR = "Assets/Images"

def init_db():
    conn = sqlite3.connect(DB_PATH)
    cursor = conn.cursor()
    
    # Artifacts (第一、二、三列神器)
    cursor.execute('''
    CREATE TABLE IF NOT EXISTS artifacts (
        id TEXT PRIMARY KEY,
        name TEXT,
        difficulty TEXT,
        tag TEXT,
        stats TEXT,
        ability1 TEXT,
        ability2 TEXT,
        image_path TEXT
    )
    ''')
    
    # Another Artifacts (异相神器)
    cursor.execute('''
    CREATE TABLE IF NOT EXISTS another_artifacts (
        id TEXT PRIMARY KEY,
        name TEXT,
        difficulty TEXT,
        tag TEXT,
        stats TEXT,
        ability1 TEXT,
        ability2 TEXT,
        image_path TEXT
    )
    ''')
    
    # Tactics (战术牌)
    cursor.execute('''
    CREATE TABLE IF NOT EXISTS tactics (
        id TEXT PRIMARY KEY,
        name TEXT,
        tag TEXT,
        ability TEXT,
        image_path TEXT
    )
    ''')
    
    # Legends (英雄面板)
    cursor.execute('''
    CREATE TABLE IF NOT EXISTS legends (
        id TEXT PRIMARY KEY,
        name TEXT,
        difficulty TEXT,
        tag TEXT,
        weapons TEXT,
        ability1 TEXT,
        ability2 TEXT,
        ability3 TEXT,
        image_path TEXT
    )
    ''')
    
    conn.commit()
    return conn

def download_image(img_name):
    os.makedirs(IMG_DIR, exist_ok=True)
    img_url = BASE_URL + "images/" + img_name
    img_path = os.path.join(IMG_DIR, img_name)
    if not os.path.exists(img_path):
        try:
            print(f"Downloading {img_url}...")
            urllib.request.urlretrieve(img_url, img_path)
            time.sleep(0.1) # Be polite
        except Exception as e:
            print(f"Failed to download {img_url}: {e}")
    return img_path

def scrape_and_store():
    print(f"Fetching data from {JSON_URL}...")
    req = urllib.request.Request(JSON_URL)
    req.add_header('User-Agent', 'Mozilla/5.0')
    response = urllib.request.urlopen(req)
    data = json.loads(response.read().decode('utf-8'))
    
    # Save a raw copy for Godot to use easily
    with open('cards.json', 'w', encoding='utf-8') as f:
        json.dump(data, f, ensure_ascii=False, indent=4)
        
    conn = init_db()
    cursor = conn.cursor()
    
    # Process Artifacts (C)
    if 'C' in data:
        for k, v in data['C'].items():
            img_name = f"{k}.jpg"
            img_path = download_image(img_name)
            cursor.execute('''
                INSERT OR REPLACE INTO artifacts 
                (id, name, difficulty, tag, stats, ability1, ability2, image_path)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?)
            ''', (k, v.get('Cname'), v.get('Cdiff'), v.get('Ctag'), v.get('CData'), 
                  v.get('Cabi1'), v.get('Cabi2'), img_path))
                  
    # Process Another Artifacts (A)
    if 'A' in data:
        for k, v in data['A'].items():
            img_name = f"A{k}.jpg"
            img_path = download_image(img_name)
            cursor.execute('''
                INSERT OR REPLACE INTO another_artifacts 
                (id, name, difficulty, tag, stats, ability1, ability2, image_path)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?)
            ''', (k, v.get('Aname'), v.get('Adiff'), v.get('Atag'), v.get('AData'), 
                  v.get('Aabi1'), v.get('Aabi2'), img_path))

    # Process Tactics (T)
    if 'T' in data:
        for k, v in data['T'].items():
            img_name = f"T{k}.jpg"
            img_path = download_image(img_name)
            cursor.execute('''
                INSERT OR REPLACE INTO tactics 
                (id, name, tag, ability, image_path)
                VALUES (?, ?, ?, ?, ?)
            ''', (k, v.get('Tname'), v.get('Ttag'), v.get('Tabi'), img_path))

    # Process Legends (L)
    if 'L' in data:
        for k, v in data['L'].items():
            img_name = f"L{k}.jpg"
            img_path = download_image(img_name)
            cursor.execute('''
                INSERT OR REPLACE INTO legends 
                (id, name, difficulty, tag, weapons, ability1, ability2, ability3, image_path)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
            ''', (k, v.get('Lname'), v.get('Ldiff'), v.get('Ltag'), v.get('Lweapon'),
                  v.get('Labi1'), v.get('Labi2'), v.get('Labi3'), img_path))

    conn.commit()
    conn.close()
    print("Scraping and database storage completed successfully!")

if __name__ == "__main__":
    scrape_and_store()
